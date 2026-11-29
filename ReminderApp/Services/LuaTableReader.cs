using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace ReminderApp.Services
{
    /// <summary>
    /// Reads a WoW SavedVariables file (top-level "Name = { ... }" assignments) into JSON nodes.
    /// Lua tables with keys 1..n become arrays, other tables become objects, empty tables become null.
    /// </summary>
    public static class LuaTableReader
    {
        public static Dictionary<string, JsonNode?> ParseAssignments(string text)
        {
            var parser = new Parser(text);
            var result = new Dictionary<string, JsonNode?>();
            parser.SkipTrivia();
            while (!parser.AtEnd)
            {
                var name = parser.ReadIdentifier();
                parser.Expect('=');
                result[name] = parser.ReadValue();
                parser.SkipTrivia();
            }
            return result;
        }

        private sealed class Parser(string s)
        {
            private int _i;

            public bool AtEnd => _i >= s.Length;

            public void SkipTrivia()
            {
                while (_i < s.Length)
                {
                    if (char.IsWhiteSpace(s[_i])) { _i++; continue; }
                    if (s[_i] == '-' && Peek(1) == '-')
                    {
                        _i += 2;
                        if (Peek(0) == '[' && Peek(1) == '[')
                        {
                            var end = s.IndexOf("]]", _i, StringComparison.Ordinal);
                            _i = end < 0 ? s.Length : end + 2;
                        }
                        else
                        {
                            while (_i < s.Length && s[_i] != '\n') _i++;
                        }
                        continue;
                    }
                    break;
                }
            }

            public void Expect(char c)
            {
                SkipTrivia();
                if (Peek(0) != c) throw Error($"expected '{c}'");
                _i++;
            }

            public string ReadIdentifier()
            {
                SkipTrivia();
                var start = _i;
                while (_i < s.Length && (char.IsLetterOrDigit(s[_i]) || s[_i] == '_')) _i++;
                if (start == _i) throw Error("expected identifier");
                return s[start.._i];
            }

            public JsonNode? ReadValue()
            {
                SkipTrivia();
                var c = Peek(0);
                if (c == '{') return ReadTable();
                if (c == '"' || c == '\'') return JsonValue.Create(ReadString());
                if (c == '-' || c == '.' || char.IsDigit(c)) return ReadNumber();

                var word = ReadIdentifier();
                return word switch
                {
                    "true" => JsonValue.Create(true),
                    "false" => JsonValue.Create(false),
                    "nil" => null,
                    _ => throw Error($"unexpected '{word}'"),
                };
            }

            private JsonNode? ReadTable()
            {
                Expect('{');
                var entries = new List<(object Key, JsonNode? Value)>();
                long nextIndex = 1;
                while (true)
                {
                    SkipTrivia();
                    if (Peek(0) == '}') { _i++; break; }

                    object key;
                    if (Peek(0) == '[')
                    {
                        _i++;
                        var keyNode = ReadValue();
                        Expect(']');
                        Expect('=');
                        key = keyNode switch
                        {
                            JsonValue v when v.TryGetValue(out long n) => n,
                            JsonValue v when v.TryGetValue(out string? str) => str,
                            _ => keyNode?.ToJsonString() ?? "",
                        };
                    }
                    else if (IsIdentifierStart(Peek(0)) && IsNamedField())
                    {
                        key = ReadIdentifier();
                        Expect('=');
                    }
                    else
                    {
                        key = nextIndex++;
                    }

                    entries.Add((key, ReadValue()));
                    SkipTrivia();
                    if (Peek(0) == ',' || Peek(0) == ';') _i++;
                }

                if (entries.Count == 0) return null;

                var isArray = entries.All(e => e.Key is long n && n >= 1 && n <= entries.Count)
                    && entries.Select(e => e.Key).Distinct().Count() == entries.Count;

                if (isArray)
                {
                    var array = new JsonArray();
                    foreach (var e in entries.OrderBy(e => (long)e.Key)) array.Add(e.Value);
                    return array;
                }

                var obj = new JsonObject();
                foreach (var (key, value) in entries)
                    obj[Convert.ToString(key, CultureInfo.InvariantCulture)!] = value;
                return obj;
            }

            // distinguishes "name = value" from a bare value such as "true"
            private bool IsNamedField()
            {
                var j = _i;
                while (j < s.Length && (char.IsLetterOrDigit(s[j]) || s[j] == '_')) j++;
                while (j < s.Length && char.IsWhiteSpace(s[j])) j++;
                return j < s.Length && s[j] == '=' && (j + 1 >= s.Length || s[j + 1] != '=');
            }

            private string ReadString()
            {
                var quote = s[_i++];
                var sb = new StringBuilder();
                while (true)
                {
                    if (_i >= s.Length) throw Error("unterminated string");
                    var c = s[_i++];
                    if (c == quote) break;
                    if (c != '\\') { sb.Append(c); continue; }

                    var e = s[_i++];
                    switch (e)
                    {
                        case 'n': sb.Append('\n'); break;
                        case 't': sb.Append('\t'); break;
                        case 'r': sb.Append('\r'); break;
                        case 'a': sb.Append('\a'); break;
                        case 'b': sb.Append('\b'); break;
                        case 'f': sb.Append('\f'); break;
                        case 'v': sb.Append('\v'); break;
                        case '\n': sb.Append('\n'); break;
                        default:
                            if (char.IsDigit(e))
                            {
                                var start = _i - 1;
                                while (_i < s.Length && _i - start < 3 && char.IsDigit(s[_i])) _i++;
                                sb.Append((char)int.Parse(s[start.._i], CultureInfo.InvariantCulture));
                            }
                            else
                            {
                                sb.Append(e);
                            }
                            break;
                    }
                }
                return sb.ToString();
            }

            private JsonNode ReadNumber()
            {
                var start = _i;
                if (Peek(0) == '-') _i++;
                while (_i < s.Length && (char.IsDigit(s[_i]) || s[_i] is '.' or 'e' or 'E' or '+' or '-')) _i++;
                var text = s[start.._i];
                if (long.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out var l))
                    return JsonValue.Create(l);
                if (double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var d))
                    return JsonValue.Create(d);
                throw Error($"bad number '{text}'");
            }

            private char Peek(int offset) => _i + offset < s.Length ? s[_i + offset] : '\0';

            private static bool IsIdentifierStart(char c) => char.IsLetter(c) || c == '_';

            private FormatException Error(string message)
            {
                var line = s.Take(Math.Min(_i, s.Length)).Count(ch => ch == '\n') + 1;
                return new FormatException($"Lua parse error on line {line}: {message}");
            }
        }
    }
}
