using System.IO;
using System.Text.Json;
using ReminderApp.Services;

namespace ReminderApp.Models
{
    // Mirrors the tables written by the OrderHallExport addon. Times are Unix seconds;
    // "secondsLeft" values are relative to the section's CapturedAt.

    public sealed class ExportDb
    {
        public int Version { get; set; }
        public Dictionary<string, CharacterData>? Characters { get; set; }

        private static readonly JsonSerializerOptions Options = new() { PropertyNameCaseInsensitive = true };

        public static ExportDb Load(string path)
        {
            // WoW may still be writing the file; retry briefly on sharing violations
            string text = "";
            for (var attempt = 0; ; attempt++)
            {
                try
                {
                    using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                    using var reader = new StreamReader(stream);
                    text = reader.ReadToEnd();
                    break;
                }
                catch (IOException) when (attempt < 5)
                {
                    Thread.Sleep(200);
                }
            }

            var vars = LuaTableReader.ParseAssignments(text);
            if (!vars.TryGetValue("OrderHallExportDB", out var node) || node is null)
                return new ExportDb();
            return node.Deserialize<ExportDb>(Options) ?? new ExportDb();
        }
    }

    public sealed class Section<T>
    {
        public double CapturedAt { get; set; }
        public List<T>? Items { get; set; }
    }

    public sealed class CharacterData
    {
        public string? Name { get; set; }
        public string? Realm { get; set; }
        public string? Class { get; set; }
        public int Level { get; set; }
        public double Gold { get; set; }
        public double UpdatedAt { get; set; }
        public List<Currency>? Currencies { get; set; }
        public ArtifactData? Artifact { get; set; }
        public Section<WorkOrder>? WorkOrders { get; set; }
        public Section<Follower>? Followers { get; set; }
        public Section<Talent>? Talents { get; set; }
        public Section<Mission>? Missions { get; set; }
        public Section<Mission>? AvailableMissions { get; set; }
    }

    public sealed class Currency
    {
        public int Id { get; set; }
        public string? Name { get; set; }
        public double Amount { get; set; }
        public double Max { get; set; }
    }

    public sealed class ArtifactData
    {
        public int ItemID { get; set; }
        public string? Name { get; set; }
        public double UnspentPower { get; set; }
        public int PointsSpent { get; set; }
        public int Tier { get; set; }
        public int TraitsAvailable { get; set; }
        public double PowerTowardNext { get; set; }
        public double PowerForNext { get; set; }
        public int? KnowledgeLevel { get; set; }
        public double? KnowledgeMultiplier { get; set; }
        public int ResearchNotesInBags { get; set; }
        public double CapturedAt { get; set; }
    }

    public sealed class WorkOrder
    {
        public string? Name { get; set; }
        public string? ItemName { get; set; }
        public int ItemID { get; set; }
        public int Capacity { get; set; }
        public int Ready { get; set; }
        public int Total { get; set; }
        public double DurationSeconds { get; set; }
        public double CurrentSecondsLeft { get; set; }
        public bool IsResearchNotes { get; set; }
    }

    public sealed class Follower
    {
        public string? Name { get; set; }
        public string? ClassName { get; set; }
        public int Level { get; set; }
        public double ItemLevel { get; set; }
        public int Quality { get; set; }
        public bool IsTroop { get; set; }
        public string? Status { get; set; }
        public double? Durability { get; set; }
        public double? MaxDurability { get; set; }
        public double? MissionSecondsLeft { get; set; }
    }

    public sealed class Talent
    {
        public int Id { get; set; }
        public string? Name { get; set; }
        public int Tier { get; set; }
        public int Column { get; set; }
        public bool Selected { get; set; }
        public bool Researched { get; set; }
        public bool IsBeingResearched { get; set; }
        public double SecondsLeft { get; set; }
        public double ResearchDuration { get; set; }
    }

    public sealed class Mission
    {
        public int Id { get; set; }
        public string? Name { get; set; }
        public int Level { get; set; }
        public double SecondsLeft { get; set; }
        public double DurationSeconds { get; set; }
        public double Cost { get; set; }
        public bool IsRare { get; set; }
        public List<string>? Followers { get; set; }
        public List<Reward>? Rewards { get; set; }
    }

    public sealed class Reward
    {
        public string? Name { get; set; }
        public double Quantity { get; set; }
        public int? ItemID { get; set; }
        public int? CurrencyID { get; set; }

        public override string ToString() => Quantity > 1 ? $"{Quantity:N0} {Name}" : Name ?? "?";
    }
}
