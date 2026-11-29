using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;

namespace ReminderApp.Models
{
    public abstract class ObservableObject : INotifyPropertyChanged
    {
        public event PropertyChangedEventHandler? PropertyChanged;

        protected void Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
        {
            if (EqualityComparer<T>.Default.Equals(field, value)) return;
            field = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
        }
    }

    public static class TimeText
    {
        public static DateTime FromUnix(double seconds) =>
            DateTimeOffset.FromUnixTimeSeconds((long)seconds).LocalDateTime;

        public static string Duration(TimeSpan t)
        {
            if (t <= TimeSpan.Zero) return "klar";
            if (t.TotalDays >= 1) return $"{(int)t.TotalDays}d {t.Hours}t";
            if (t.TotalHours >= 1) return $"{(int)t.TotalHours}t {t.Minutes:00}m";
            return $"{t.Minutes}m {t.Seconds:00}s";
        }

        public static string Ago(DateTime when)
        {
            var t = DateTime.Now - when;
            if (t.TotalMinutes < 1) return "lige nu";
            if (t.TotalHours < 1) return $"{(int)t.TotalMinutes} min siden";
            if (t.TotalDays < 1) return $"{(int)t.TotalHours} t siden";
            return $"{(int)t.TotalDays} d siden";
        }
    }

    /// <summary>A row with a live countdown (work order, mission, research).</summary>
    public abstract class TimerRow : ObservableObject
    {
        private string _status = "";
        private double _progress;
        private bool _isReady;

        public string Title { get; init; } = "";
        public string Detail { get; init; } = "";
        public bool IsHighlighted { get; init; }

        public string Status { get => _status; protected set => Set(ref _status, value); }
        public double Progress { get => _progress; protected set => Set(ref _progress, value); }
        public bool IsReady { get => _isReady; protected set => Set(ref _isReady, value); }

        public abstract void Tick(DateTime now);
    }

    /// <summary>Single countdown: mission or class hall research.</summary>
    public sealed class CountdownRow : TimerRow
    {
        public DateTime EndsAt { get; init; }
        public double DurationSeconds { get; init; }

        public override void Tick(DateTime now)
        {
            var left = EndsAt - now;
            IsReady = left <= TimeSpan.Zero;
            Status = IsReady ? "Færdig" : $"{TimeText.Duration(left)}  ·  {EndsAt:ddd HH:mm}";
            Progress = DurationSeconds > 0 ? Math.Clamp(1 - left.TotalSeconds / DurationSeconds, 0, 1) : (IsReady ? 1 : 0);
        }
    }

    /// <summary>Work order queue: one shipment in progress, the rest wait behind it.</summary>
    public sealed class WorkOrderRow : TimerRow
    {
        public WorkOrder Order { get; init; } = new();
        public DateTime CapturedAt { get; init; }

        public override void Tick(DateTime now)
        {
            var o = Order;
            var elapsed = (now - CapturedAt).TotalSeconds;
            var readyNow = OrderHallMath.ReadyAt(o, elapsed);
            var stillWaiting = o.Total - readyNow;
            if (stillWaiting > 0)
            {
                var nextIn = TimeSpan.FromSeconds(OrderHallMath.NextReadySeconds(o, readyNow) - elapsed);
                var allIn = TimeSpan.FromSeconds(OrderHallMath.AllReadySeconds(o) - elapsed);
                Status = $"{readyNow}/{o.Total} klar  ·  næste {TimeText.Duration(nextIn)}"
                         + (stillWaiting > 1 ? $"  ·  alle {TimeText.Duration(allIn)} ({now + allIn:ddd HH:mm})" : "");
                Progress = o.DurationSeconds > 0 ? Math.Clamp(1 - nextIn.TotalSeconds / o.DurationSeconds, 0, 1) : 0;
            }
            else
            {
                Status = o.Total > 0 ? $"{readyNow}/{o.Total} klar til afhentning" : "Intet i kø";
                Progress = o.Total > 0 ? 1 : 0;
            }
            IsReady = readyNow > 0;
        }
    }

    /// <summary>Work order queue math; all seconds are relative to the snapshot.</summary>
    public static class OrderHallMath
    {
        public static int Waiting(WorkOrder o) => Math.Max(0, o.Total - o.Ready);

        public static int ReadyAt(WorkOrder o, double elapsedSeconds)
        {
            var waiting = Waiting(o);
            if (waiting == 0 || elapsedSeconds < o.CurrentSecondsLeft) return o.Ready;
            var finished = o.DurationSeconds > 0
                ? 1 + (int)((elapsedSeconds - o.CurrentSecondsLeft) / o.DurationSeconds)
                : waiting;
            return o.Ready + Math.Min(finished, waiting);
        }

        public static double NextReadySeconds(WorkOrder o, int readyNow) =>
            o.CurrentSecondsLeft + (readyNow - o.Ready) * o.DurationSeconds;

        public static double AllReadySeconds(WorkOrder o) =>
            o.CurrentSecondsLeft + Math.Max(0, Waiting(o) - 1) * o.DurationSeconds;
    }

    public sealed record FollowerRow(string Name, string Info, string Status);

    public sealed record AvailableMissionRow(string Name, string Info, string Rewards, bool IsRare);

    public sealed class CharacterViewModel : ObservableObject
    {
        private string _updatedText = "";

        public CharacterViewModel(CharacterData data)
        {
            Name = data.Name ?? "?";
            Realm = data.Realm ?? "";
            ClassColor = ClassColors.TryGetValue(data.Class ?? "", out var color) ? color : "#333333";
            Summary = $"Level {data.Level} {PrettyClass(data.Class)}  ·  {data.Gold:N0}g";
            UpdatedAt = TimeText.FromUnix(data.UpdatedAt);
            Currencies = string.Join("   ", (data.Currencies ?? new()).Select(c => $"{c.Name}: {c.Amount:N0}"));

            var a = data.Artifact;
            if (a?.Name is not null)
            {
                ArtifactName = a.Name;
                ArtifactTraits = $"{a.PointsSpent} traits  ·  {a.UnspentPower:N0} ubrugt AP";
                ArtifactNext = a.TraitsAvailable > 0
                    ? $"{a.TraitsAvailable} trait(s) kan købes nu, {a.PowerTowardNext:N0} / {a.PowerForNext:N0} mod den næste"
                    : $"{a.PowerTowardNext:N0} / {a.PowerForNext:N0} mod næste trait";
                ArtifactProgress = a.PowerForNext > 0 ? Math.Clamp(a.PowerTowardNext / a.PowerForNext, 0, 1) : 0;
            }
            KnowledgeText = a?.KnowledgeLevel is int k
                ? $"Artifact Knowledge {k}" + (a.KnowledgeMultiplier is double mult && mult > 0 ? $"  (x{mult:0.##} AP)" : "")
                : "Artifact Knowledge ukendt – åbn dit artifact-våben i spillet én gang";
            NotesInBags = a is { ResearchNotesInBags: > 0 }
                ? $"{a.ResearchNotesInBags} Artifact Research Notes i tasken – brug dem!"
                : "";

            if (data.WorkOrders?.Items is { } orders)
            {
                var captured = TimeText.FromUnix(data.WorkOrders.CapturedAt);
                foreach (var o in orders.OrderByDescending(o => o.IsResearchNotes).ThenBy(o => o.Name))
                {
                    WorkOrders.Add(new WorkOrderRow
                    {
                        Title = o.Name ?? "?",
                        Detail = o.ItemName is { Length: > 0 } item && item != o.Name ? item : "",
                        IsHighlighted = o.IsResearchNotes,
                        Order = o,
                        CapturedAt = captured,
                    });
                }
            }

            if (data.Talents?.Items is { } talents)
            {
                var captured = TimeText.FromUnix(data.Talents.CapturedAt);
                foreach (var t in talents.Where(t => t.IsBeingResearched))
                {
                    Research.Add(new CountdownRow
                    {
                        Title = t.Name ?? "?",
                        Detail = $"Tier {t.Tier}",
                        EndsAt = captured.AddSeconds(t.SecondsLeft),
                        DurationSeconds = t.ResearchDuration,
                        IsHighlighted = true,
                    });
                }
                var unlocked = talents.Where(t => t.Selected || t.Researched).Select(t => t.Tier).Distinct().Count();
                var maxTier = talents.Count == 0 ? 0 : talents.Max(t => t.Tier);
                ResearchSummary = $"{unlocked} / {maxTier} tiers låst op"
                    + (Research.Count == 0 ? "  ·  intet under research" : "");
                ResearchedTalents = talents.Where(t => t.Selected).OrderBy(t => t.Tier)
                    .Select(t => $"Tier {t.Tier}: {t.Name}").ToList();
            }

            if (data.Missions?.Items is { } missions)
            {
                var captured = TimeText.FromUnix(data.Missions.CapturedAt);
                foreach (var m in missions.OrderBy(m => m.SecondsLeft))
                {
                    Missions.Add(new CountdownRow
                    {
                        Title = m.Name ?? "?",
                        Detail = string.Join(", ", m.Rewards ?? new())
                                 + (m.Followers is { Count: > 0 } f ? $"   —   {string.Join(", ", f)}" : ""),
                        EndsAt = captured.AddSeconds(m.SecondsLeft),
                        DurationSeconds = m.DurationSeconds,
                    });
                }
            }

            AvailableMissions = (data.AvailableMissions?.Items ?? new())
                .OrderByDescending(m => m.IsRare).ThenBy(m => m.DurationSeconds)
                .Select(m => new AvailableMissionRow(
                    m.Name ?? "?",
                    $"{TimeText.Duration(TimeSpan.FromSeconds(m.DurationSeconds))}  ·  {m.Cost:N0} OR",
                    string.Join(", ", m.Rewards ?? new()),
                    m.IsRare))
                .ToList();

            Followers = (data.Followers?.Items ?? new())
                .OrderBy(f => f.IsTroop).ThenByDescending(f => f.ItemLevel)
                .Select(f => new FollowerRow(
                    f.Name ?? "?",
                    f.IsTroop
                        ? $"Troop  ·  {f.Durability ?? 0}/{f.MaxDurability ?? 0} vitality"
                        : $"{f.ClassName}  ·  ilvl {f.ItemLevel:0}",
                    string.IsNullOrEmpty(f.Status) ? "Ledig" : f.Status!))
                .ToList();

            Tick(DateTime.Now);
        }

        public string Name { get; }
        public string Realm { get; }
        public string ClassColor { get; }
        public string Summary { get; }
        public DateTime UpdatedAt { get; }
        public string Currencies { get; }

        public string? ArtifactName { get; }
        public string ArtifactTraits { get; } = "";
        public string ArtifactNext { get; } = "";
        public double ArtifactProgress { get; }
        public string KnowledgeText { get; }
        public string NotesInBags { get; }

        public List<WorkOrderRow> WorkOrders { get; } = new();
        public List<CountdownRow> Research { get; } = new();
        public string ResearchSummary { get; } = "Ingen class hall research-data endnu";
        public List<string> ResearchedTalents { get; } = new();
        public List<CountdownRow> Missions { get; } = new();
        public List<AvailableMissionRow> AvailableMissions { get; }
        public List<FollowerRow> Followers { get; }

        public string UpdatedText { get => _updatedText; private set => Set(ref _updatedText, value); }

        public void Tick(DateTime now)
        {
            foreach (var row in WorkOrders.Cast<TimerRow>().Concat(Research).Concat(Missions))
                row.Tick(now);
            UpdatedText = $"Snapshot {TimeText.Ago(UpdatedAt)}";
        }

        public static string PrettyClass(string? classFile) => classFile switch
        {
            null or "" => "",
            "DEATHKNIGHT" => "Death Knight",
            "DEMONHUNTER" => "Demon Hunter",
            _ => char.ToUpper(classFile[0]) + classFile[1..].ToLower(),
        };

        // darker variants of the in-game class colours so they read on a white background
        private static readonly Dictionary<string, string> ClassColors = new()
        {
            ["DEATHKNIGHT"] = "#C41E3A", ["DEMONHUNTER"] = "#A330C9", ["DRUID"] = "#D9650A",
            ["HUNTER"] = "#5E8F2E", ["MAGE"] = "#1A8FB5", ["MONK"] = "#00A86B",
            ["PALADIN"] = "#D1609A", ["PRIEST"] = "#666666", ["ROGUE"] = "#B8A600",
            ["SHAMAN"] = "#0070DD", ["WARLOCK"] = "#6466D6", ["WARRIOR"] = "#9C7348",
        };
    }
}
