// ITCore - user interface translation.
// A language file maps English texts (keys) to translated texts. Three kinds of match, tried in order:
//   1. exact text                         "Basic infos"                       -> "Informacion basica"
//   2. template with markers {0} {1} ...  "Account {0} has been deleted"      -> "La cuenta {0} fue eliminada"
//      (markers may be reordered in the translation)
//   3. multi-line text: each line is translated on its own (used for messages built from several parts)
// Values captured by a marker are translated too, so "Steps:\n{0}" can contain translated step names.
// Unknown text is shown as it is: a missing translation never breaks the screen.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;

namespace ITCore.UI
{
    public static class Translator
    {
        class Template
        {
            public Regex Pattern;
            public string Translation;
            public int Markers;
        }

        static readonly Dictionary<string, string> exact = new Dictionary<string, string>(StringComparer.Ordinal);
        static readonly Dictionary<string, string> exactLoose = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        static readonly List<Template> templates = new List<Template>();

        public static bool Active { get { return exact.Count > 0 || templates.Count > 0; } }

        public static void Clear() { exact.Clear(); exactLoose.Clear(); templates.Clear(); }

        public static void Load(IDictionary<string, string> strings)
        {
            Clear();
            if (strings == null) return;
            foreach (KeyValuePair<string, string> kv in strings)
            {
                if (string.IsNullOrEmpty(kv.Key) || string.IsNullOrEmpty(kv.Value)) continue;
                if (Regex.IsMatch(kv.Key, @"\{\d+\}"))
                {
                    templates.Add(BuildTemplate(kv.Key, kv.Value));
                }
                else { exact[kv.Key] = kv.Value; if (!exactLoose.ContainsKey(kv.Key)) exactLoose[kv.Key] = kv.Value; }
            }
            // Longer (more specific) templates first, so "A {0} B {1}" wins over "A {0}".
            templates.Sort(delegate (Template a, Template b) { return b.Pattern.ToString().Length.CompareTo(a.Pattern.ToString().Length); });
        }

        static Template BuildTemplate(string key, string translation)
        {
            StringBuilder rx = new StringBuilder("^");
            int pos = 0, count = 0;
            foreach (Match m in Regex.Matches(key, @"\{(\d+)\}"))
            {
                rx.Append(Regex.Escape(key.Substring(pos, m.Index - pos)));
                rx.Append("(?<g" + m.Groups[1].Value + ">.*?)");
                pos = m.Index + m.Length;
                count++;
            }
            rx.Append(Regex.Escape(key.Substring(pos)));
            rx.Append("$");
            return new Template { Pattern = new Regex(rx.ToString(), RegexOptions.Singleline | RegexOptions.CultureInvariant), Translation = translation, Markers = count };
        }

        public static string T(string text)
        {
            if (string.IsNullOrEmpty(text) || !Active) return text;
            string trimmed = text.Trim();
            if (trimmed.Length == 0) return text;

            string result;
            if (TryTranslate(trimmed, out result, true))
            {
                int lead = text.Length - text.TrimStart().Length;
                int trail = text.Length - text.TrimEnd().Length;
                return text.Substring(0, lead) + result + text.Substring(text.Length - trail);
            }
            return text;
        }

        static bool TryTranslate(string text, out string result, bool allowLines)
        {
            string t;
            if (exact.TryGetValue(text, out t) || exactLoose.TryGetValue(text, out t)) { result = t; return true; }

            foreach (Template tpl in templates)
            {
                Match m = tpl.Pattern.Match(text);
                if (!m.Success) continue;
                string outText = tpl.Translation;
                // Replace from the highest marker down so {1} is not confused with {10}.
                for (int i = tpl.Markers + 9; i >= 0; i--)
                {
                    Group g = m.Groups["g" + i];
                    if (!g.Success) continue;
                    outText = outText.Replace("{" + i + "}", T(g.Value));
                }
                result = outText;
                return true;
            }

            if (allowLines && text.IndexOf('\n') >= 0)
            {
                string[] lines = text.Split('\n');
                bool any = false;
                for (int i = 0; i < lines.Length; i++)
                {
                    string raw = lines[i];
                    string line = raw.TrimEnd('\r');
                    if (line.Trim().Length == 0) continue;
                    string tr;
                    if (TryTranslate(line.Trim(), out tr, false))
                    {
                        int lead = line.Length - line.TrimStart().Length;
                        lines[i] = line.Substring(0, lead) + tr + (raw.EndsWith("\r") ? "\r" : "");
                        any = true;
                    }
                }
                if (any) { result = string.Join("\n", lines); return true; }
            }
            result = text;
            return false;
        }

        // ---- applying translations to a window ------------------------------------------------

        public static void TranslateTree(DependencyObject root)
        {
            if (root == null || !Active) return;
            Translate(root);
            foreach (object child in LogicalTreeHelper.GetChildren(root))
            {
                DependencyObject d = child as DependencyObject;
                if (d != null) TranslateTree(d);
            }
        }

        static void Translate(DependencyObject o)
        {
            Window w = o as Window;
            if (w != null && w.Title != null) w.Title = T(w.Title);

            TextBlock tb = o as TextBlock;
            if (tb != null && tb.Inlines.Count <= 1 && !string.IsNullOrEmpty(tb.Text)) tb.Text = T(tb.Text);

            HeaderedContentControl hc = o as HeaderedContentControl;
            if (hc != null && hc.Header is string) hc.Header = T((string)hc.Header);

            TabItem ti = o as TabItem;
            if (ti != null && ti.Header is string) ti.Header = T((string)ti.Header);

            ContentControl cc = o as ContentControl;
            if (cc != null && cc.Content is string) cc.Content = T((string)cc.Content);

            FrameworkElement fe = o as FrameworkElement;
            if (fe != null)
            {
                if (fe.ToolTip is string) fe.ToolTip = T((string)fe.ToolTip);
                if (fe is TabControl && fe.Tag is string) fe.Tag = T((string)fe.Tag);
            }

            DataGrid dg = o as DataGrid;
            if (dg != null)
            {
                foreach (DataGridColumn col in dg.Columns)
                    if (col.Header is string) col.Header = T((string)col.Header);
            }
        }
    }
}
