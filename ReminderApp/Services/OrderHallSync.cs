using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Windows.Threading;
using ReminderApp.Models;

namespace ReminderApp.Services
{
    /// <summary>
    /// Watches the OrderHallExport addon's SavedVariables file and turns upcoming
    /// order hall completions into reminders.
    /// </summary>
    public class OrderHallSync : IDisposable
    {
        public const string SourcePrefix = "wow:";
        private const string FileName = "OrderHallExport.lua";
        private static readonly TimeSpan DueTolerance = TimeSpan.FromMinutes(2);

        private readonly string _settingsFile;
        private readonly DispatcherTimer _debounce;
        private FileSystemWatcher? _watcher;

        public string? FilePath { get; private set; }
        public ExportDb? Latest { get; private set; }
        public string? LastError { get; private set; }

        /// <summary>Raised on the UI thread after the file was (re)loaded.</summary>
        public event Action? Updated;

        public OrderHallSync()
        {
            var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "ReminderApp");
            Directory.CreateDirectory(dir);
            _settingsFile = Path.Combine(dir, "orderhall.json");

            // WoW writes the file in several steps; wait for it to settle
            _debounce = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.5) };
            _debounce.Tick += (_, _) => { _debounce.Stop(); Reload(); };

            FilePath = LoadSettings().SavedVariablesPath;
            StartWatcher();
        }

        public void SetPath(string path)
        {
            FilePath = path;
            File.WriteAllText(_settingsFile, JsonSerializer.Serialize(new Settings { SavedVariablesPath = path }));
            StartWatcher();
            Reload();
        }

        /// <summary>Finds the newest OrderHallExport.lua under a WoW (or WTF) folder.</summary>
        public static string? FindInWowFolder(string folder)
        {
            var roots = new[] { Path.Combine(folder, "WTF", "Account"), Path.Combine(folder, "Account"), folder };
            foreach (var root in roots.Where(Directory.Exists))
            {
                var hit = Directory.EnumerateDirectories(root)
                    .Select(account => Path.Combine(account, "SavedVariables", FileName))
                    .Where(File.Exists)
                    .OrderByDescending(File.GetLastWriteTime)
                    .FirstOrDefault();
                if (hit != null) return hit;
            }
            return null;
        }

        public void Reload()
        {
            if (string.IsNullOrEmpty(FilePath) || !File.Exists(FilePath))
            {
                Latest = null;
                LastError = string.IsNullOrEmpty(FilePath) ? null : $"Filen findes ikke: {FilePath}";
            }
            else
            {
                try
                {
                    Latest = ExportDb.Load(FilePath);
                    LastError = null;
                }
                catch (Exception ex)
                {
                    LastError = ex.Message;
                }
            }
            Updated?.Invoke();
        }

        /// <summary>
        /// Adds/updates/closes the "wow:" reminders to match the latest snapshot.
        /// Returns true when the reminder list changed.
        /// </summary>
        public bool ApplyTo(List<Reminder> reminders)
        {
            if (Latest?.Characters == null) return false;

            var desired = Latest.Characters.Values.SelectMany(BuildReminders).ToDictionary(d => d.Source);
            var changed = false;

            foreach (var r in reminders.Where(r => r.Source.StartsWith(SourcePrefix)))
            {
                if (desired.Remove(r.Source, out var d))
                {
                    // SourceDueAt is null when we closed it ourselves because it vanished from a snapshot
                    var sourceMoved = r.SourceDueAt is not DateTime old || (old - d.DueAt).Duration() > DueTolerance;
                    if (sourceMoved)
                    {
                        // a new cycle in game (or back after a snapshot missed it): take its time and reopen
                        r.DueAt = d.DueAt;
                        r.SourceDueAt = d.DueAt;
                        if (r.Status == ReminderStatus.Done) r.Status = ReminderStatus.Pending;
                        changed = true;
                    }
                    else if (r.Status == ReminderStatus.Done && d.DueAt > DateTime.Now)
                    {
                        // still running in game and not due yet, so it can't have been handled;
                        // this also reopens reminders closed by an older, incomplete snapshot
                        r.Status = ReminderStatus.Pending;
                        changed = true;
                    }
                    if (r.Text != d.Text || r.Notes != d.Notes)
                    {
                        r.Text = d.Text;
                        r.Notes = d.Notes;
                        changed = true;
                    }
                }
                else if (r.Status != ReminderStatus.Done && BelongsToKnownCharacter(r.Source))
                {
                    // no longer running in game (collected, or nothing queued) - or the snapshot
                    // just missed it; forgetting SourceDueAt lets it reopen if it shows up again
                    r.Status = ReminderStatus.Done;
                    r.SourceDueAt = null;
                    changed = true;
                }
            }

            foreach (var d in desired.Values)
            {
                d.SourceDueAt = d.DueAt;
                reminders.Add(d);
                changed = true;
            }
            return changed;
        }

        private bool BelongsToKnownCharacter(string source) =>
            Latest?.Characters?.Values.Any(c => source.StartsWith(CharacterPrefix(c))) == true;

        private static string CharacterPrefix(CharacterData c) => $"{SourcePrefix}{c.Realm}-{c.Name}:";

        // Only things still in progress get a reminder; anything already finished at
        // snapshot time was seen in game moments ago.
        private static IEnumerable<Reminder> BuildReminders(CharacterData c)
        {
            var prefix = CharacterPrefix(c);
            var who = $"{c.Name} ({c.Realm})";

            if (c.WorkOrders?.Items is { } orders)
            {
                var captured = TimeText.FromUnix(c.WorkOrders.CapturedAt);
                foreach (var o in orders.Where(o => OrderHallMath.Waiting(o) > 0))
                {
                    // research notes: ping for each note; other work orders: when the whole queue is done
                    var due = captured.AddSeconds(o.IsResearchNotes ? o.CurrentSecondsLeft : OrderHallMath.AllReadySeconds(o));
                    yield return new Reminder
                    {
                        Source = $"{prefix}workorder:{o.Name}",
                        Text = o.IsResearchNotes
                            ? $"WoW: {o.Name} klar – {who}"
                            : $"WoW: {o.Name} færdige ({o.Total}/{o.Total}) – {who}",
                        Notes = $"{who}  ·  " + (o.IsResearchNotes
                            ? $"{o.Ready + 1}/{o.Total} klar ved forfald"
                            : $"Kø: {o.Total} ordrer, kapacitet {o.Capacity}"),
                        DueAt = due,
                    };
                }
            }

            if (c.Talents?.Items is { } talents)
            {
                var captured = TimeText.FromUnix(c.Talents.CapturedAt);
                foreach (var t in talents.Where(t => t.IsBeingResearched))
                {
                    yield return new Reminder
                    {
                        Source = $"{prefix}talent",
                        Text = $"WoW: Class hall research færdig: {t.Name} – {who}",
                        Notes = $"{who}  ·  Tier {t.Tier}",
                        DueAt = captured.AddSeconds(t.SecondsLeft),
                    };
                }
            }

            if (c.Missions?.Items is { Count: > 0 } missions)
            {
                var captured = TimeText.FromUnix(c.Missions.CapturedAt);
                yield return new Reminder
                {
                    Source = $"{prefix}missions",
                    Text = $"WoW: Alle {missions.Count} missions færdige – {who}",
                    Notes = $"{who}  ·  " + string.Join(", ", missions.OrderBy(m => m.SecondsLeft).Select(m => m.Name)),
                    DueAt = captured.AddSeconds(missions.Max(m => m.SecondsLeft)),
                };
            }
        }

        private void StartWatcher()
        {
            _watcher?.Dispose();
            _watcher = null;
            var dir = Path.GetDirectoryName(FilePath);
            if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) return;

            _watcher = new FileSystemWatcher(dir, FileName)
            {
                NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.Size,
                EnableRaisingEvents = true,
            };
            FileSystemEventHandler onChange = (_, _) => _debounce.Dispatcher.BeginInvoke(() => { _debounce.Stop(); _debounce.Start(); });
            _watcher.Changed += onChange;
            _watcher.Created += onChange;
            _watcher.Renamed += (s, e) => onChange(s, e);
        }

        private Settings LoadSettings()
        {
            try
            {
                if (File.Exists(_settingsFile))
                    return JsonSerializer.Deserialize<Settings>(File.ReadAllText(_settingsFile)) ?? new Settings();
            }
            catch { }
            return new Settings();
        }

        public void Dispose()
        {
            _watcher?.Dispose();
            _debounce.Stop();
        }

        private class Settings
        {
            public string? SavedVariablesPath { get; set; }
        }
    }
}
