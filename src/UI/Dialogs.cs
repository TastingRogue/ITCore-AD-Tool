// ITCore - message dialogs without third-party UI libraries.
// Same call shape as MahApps' DialogManager so existing call sites only change the type name:
//   [ITCore.UI.Dialogs]::ShowMessageAsync($window, "Success", "Done")                 -> non-blocking toast
//   [ITCore.UI.Dialogs]::ShowModalMessageExternal($window, "Title", "Text", $style)   -> modal, returns choice
// Colors come from the theme dictionaries of ThemeSource (Brush.* keys) with light fallbacks.
using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Threading;

namespace ITCore.UI
{
    public enum DialogStyle { Affirmative, AffirmativeAndNegative }
    public enum DialogChoice { Affirmative, Negative }
    public enum DialogKind { Info, Success, Warning, Error }

    public static class Dialogs
    {
        // Element used to look up theme resources (usually the main window).
        public static FrameworkElement ThemeSource;
        // Test hooks: when AutoAnswer is set, modal dialogs return it without showing a window and record what they would show.
        public static DialogChoice? AutoAnswer;
        public static string LastModalTitle;
        public static string LastModalMessage;
        public static readonly List<Window> ActiveToasts = new List<Window>();

        public static DialogKind KindOf(string title)
        {
            string t = (title ?? "").ToLowerInvariant();
            if (t.Contains("success")) return DialogKind.Success;
            if (t.Contains("oops") || t.Contains("error") || t.Contains("fail")) return DialogKind.Error;
            if (t.Contains("warn") || t.Contains("dry")) return DialogKind.Warning;
            return DialogKind.Info;
        }

        public static string CleanTitle(string title)
        {
            if (string.IsNullOrEmpty(title)) return "";
            return Regex.Replace(title, @"\s*:-?[()]\s*$", "").Trim();
        }

        static Brush Res(string key, string fallbackHex)
        {
            Brush b = null;
            if (ThemeSource != null) b = ThemeSource.TryFindResource(key) as Brush;
            if (b != null) return b;
            return (Brush)new BrushConverter().ConvertFromString(fallbackHex);
        }

        static Brush KindBrush(DialogKind k)
        {
            switch (k)
            {
                case DialogKind.Success: return Res("Brush.Success", "#16A34A");
                case DialogKind.Error: return Res("Brush.Danger", "#DC2626");
                case DialogKind.Warning: return Res("Brush.Warning", "#D97706");
                default: return Res("Brush.Primary", "#2563EB");
            }
        }

        static string KindGlyph(DialogKind k)
        {
            switch (k)
            {
                case DialogKind.Success: return "\uE73E";
                case DialogKind.Error: return "\uE783";
                case DialogKind.Warning: return "\uE7BA";
                default: return "\uE946";
            }
        }

        static bool UsableOwner(Window owner)
        {
            return owner != null && owner.IsLoaded && owner.IsVisible;
        }

        static FrameworkElement BuildCard(DialogKind kind, string title, string message, bool showClose, Action onClose, out Border card)
        {
            Brush accent = KindBrush(kind);
            card = new Border
            {
                Background = Res("Brush.Surface", "#FFFFFF"),
                BorderBrush = Res("Brush.Border", "#E1E5EB"),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(10),
                Margin = new Thickness(14),
                Effect = new DropShadowEffect { BlurRadius = 18, ShadowDepth = 3, Opacity = 0.25, Color = Colors.Black }
            };

            Grid grid = new Grid { Margin = new Thickness(0) };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(5) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            Border bar = new Border { Background = accent, CornerRadius = new CornerRadius(10, 0, 0, 10) };
            Grid.SetColumn(bar, 0);

            TextBlock glyph = new TextBlock
            {
                Text = KindGlyph(kind),
                FontFamily = new FontFamily("Segoe MDL2 Assets"),
                FontSize = 22,
                Foreground = accent,
                Margin = new Thickness(16, 16, 4, 0),
                VerticalAlignment = VerticalAlignment.Top
            };
            Grid.SetColumn(glyph, 1);

            StackPanel text = new StackPanel { Margin = new Thickness(10, 14, 12, 16) };
            Brush fg = Res("Brush.Text", "#1F2937");
            if (!string.IsNullOrEmpty(title))
                text.Children.Add(new TextBlock { Text = CleanTitle(Translator.T(title)), FontWeight = FontWeights.SemiBold, FontSize = 14, Foreground = fg, TextWrapping = TextWrapping.Wrap });
            if (!string.IsNullOrEmpty(message))
                text.Children.Add(new TextBlock { Text = Translator.T(message), FontSize = 13, Foreground = Res("Brush.TextMuted", "#6B7280"), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 0) });
            Grid.SetColumn(text, 2);

            grid.Children.Add(bar);
            grid.Children.Add(glyph);
            grid.Children.Add(text);

            if (showClose)
            {
                TextBlock x = new TextBlock
                {
                    Text = "\uE711",
                    FontFamily = new FontFamily("Segoe MDL2 Assets"),
                    FontSize = 11,
                    Foreground = Res("Brush.TextMuted", "#6B7280"),
                    Margin = new Thickness(0, 12, 12, 0),
                    VerticalAlignment = VerticalAlignment.Top,
                    Cursor = Cursors.Hand
                };
                x.MouseLeftButtonUp += delegate { if (onClose != null) onClose(); };
                Grid.SetColumn(x, 3);
                grid.Children.Add(x);
            }

            card.Child = grid;
            return card;
        }

        // ---- Toast (non-blocking) -------------------------------------------------------

        public static Window BuildToast(string title, string message)
        {
            DialogKind kind = KindOf(title);
            Border card;
            Window w = new Window
            {
                WindowStyle = WindowStyle.None,
                AllowsTransparency = true,
                Background = Brushes.Transparent,
                ShowInTaskbar = false,
                ShowActivated = false,
                Topmost = true,
                ResizeMode = ResizeMode.NoResize,
                SizeToContent = SizeToContent.WidthAndHeight,
                MinWidth = 320,
                MaxWidth = 480,
                Focusable = false
            };
            w.Content = BuildCard(kind, title, message, true, delegate { CloseToast(w); }, out card);
            card.MouseLeftButtonUp += delegate { CloseToast(w); };
            w.Tag = kind;
            return w;
        }

        static void CloseToast(Window w)
        {
            if (!ActiveToasts.Contains(w)) return;
            ActiveToasts.Remove(w);
            try { w.Close(); } catch { }
            Reflow();
        }

        static Rect Area(Window owner)
        {
            if (UsableOwner(owner) && owner.WindowState != WindowState.Minimized)
                return new Rect(owner.Left, owner.Top, owner.ActualWidth, owner.ActualHeight);
            return SystemParameters.WorkArea;
        }

        static Window _anchor;

        static void Reflow()
        {
            Rect a = Area(_anchor);
            double bottom = a.Bottom - 6;
            for (int i = ActiveToasts.Count - 1; i >= 0; i--)
            {
                Window t = ActiveToasts[i];
                t.Left = a.Right - t.ActualWidth - 6;
                t.Top = bottom - t.ActualHeight;
                bottom = t.Top - 2;
            }
        }

        public static void ShowMessageAsync(Window owner, string title, string message, DialogStyle style = DialogStyle.Affirmative)
        {
            Dispatcher d = owner != null ? owner.Dispatcher : Dispatcher.CurrentDispatcher;
            Action show = delegate
            {
                _anchor = owner;
                Window w = BuildToast(title, message);
                ActiveToasts.Add(w);
                w.Show();
                w.UpdateLayout();
                Reflow();

                DispatcherTimer timer = new DispatcherTimer();
                DialogKind k = (DialogKind)w.Tag;
                timer.Interval = TimeSpan.FromSeconds(k == DialogKind.Error ? 9 : 5);
                timer.Tick += delegate { timer.Stop(); CloseToast(w); };
                timer.Start();
            };
            if (d.CheckAccess()) show(); else d.BeginInvoke(show);
        }

        // ---- Modal ----------------------------------------------------------------------

        public static Window BuildModal(string title, string message, DialogStyle style, out Button affirmative, out Button negative, UIElement extra = null)
        {
            DialogKind kind = style == DialogStyle.AffirmativeAndNegative ? DialogKind.Warning : KindOf(title);
            Border card;
            Window w = new Window
            {
                WindowStyle = WindowStyle.None,
                AllowsTransparency = true,
                Background = Brushes.Transparent,
                ShowInTaskbar = false,
                Topmost = true,
                ResizeMode = ResizeMode.NoResize,
                SizeToContent = SizeToContent.WidthAndHeight,
                MinWidth = 400,
                MaxWidth = 560
            };
            FrameworkElement top = BuildCard(kind, title, message, false, null, out card);

            Style btnStyle = ThemeSource != null ? ThemeSource.TryFindResource("SquareButtonStyle") as Style : null;

            affirmative = new Button
            {
                Content = Translator.T(style == DialogStyle.AffirmativeAndNegative ? "Confirm" : "OK"),
                MinWidth = 96,
                Margin = new Thickness(8, 0, 0, 0),
                IsDefault = true,
                Background = style == DialogStyle.AffirmativeAndNegative ? KindBrush(DialogKind.Error) : Res("Brush.Primary", "#2563EB"),
                Foreground = Brushes.White
            };
            if (btnStyle != null) affirmative.Style = btnStyle;

            negative = new Button
            {
                Content = Translator.T("Cancel"),
                MinWidth = 96,
                IsCancel = true,
                Background = Res("Brush.SurfaceAlt", "#EEF1F6"),
                Foreground = Res("Brush.Text", "#1F2937"),
                Visibility = style == DialogStyle.AffirmativeAndNegative ? Visibility.Visible : Visibility.Collapsed
            };
            if (btnStyle != null) negative.Style = btnStyle;
            // Local values above must win over the style defaults.
            affirmative.Background = style == DialogStyle.AffirmativeAndNegative ? KindBrush(DialogKind.Error) : Res("Brush.Primary", "#2563EB");
            negative.Background = Res("Brush.SurfaceAlt", "#EEF1F6");

            StackPanel buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(16, 0, 16, 16) };
            buttons.Children.Add(negative);
            buttons.Children.Add(affirmative);

            // Buttons go inside the card, below the message.
            Grid inner = (Grid)card.Child;
            StackPanel wrapper = new StackPanel();
            card.Child = wrapper;
            wrapper.Children.Add(inner);
            if (extra != null) wrapper.Children.Add(extra);
            wrapper.Children.Add(buttons);

            w.Content = top;
            w.MouseLeftButtonDown += delegate (object s, MouseButtonEventArgs e)
            {
                if (e.ButtonState == MouseButtonState.Pressed && !(e.OriginalSource is Button)) { try { w.DragMove(); } catch { } }
            };
            return w;
        }

        public static string LastTypedExpected;
        // Confirmation that asks the admin to type the account name before the Confirm button works. For deletes, which cannot be undone.
        public static DialogChoice ShowTypedConfirmation(Window owner, string title, string message, string expected, string prompt)
        {
            LastModalTitle = title; LastModalMessage = message; LastTypedExpected = expected;
            if (AutoAnswer.HasValue) return AutoAnswer.Value;
            TextBlock hint = new TextBlock { Text = Translator.T(prompt) + " " + expected, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(57, 0, 16, 6), Foreground = Res("Brush.TextMuted", "#6B7280"), FontSize = 12 };
            TextBox box = new TextBox { Margin = new Thickness(57, 0, 16, 14), MinHeight = 32, Padding = new Thickness(8, 5, 8, 5) };
            Style inputStyle = ThemeSource != null ? ThemeSource.TryFindResource(typeof(TextBox)) as Style : null;
            if (inputStyle != null) box.Style = inputStyle;
            StackPanel extra = new StackPanel();
            extra.Children.Add(hint);
            extra.Children.Add(box);
            Button yes, no;
            Window w = BuildModal(title, message, DialogStyle.AffirmativeAndNegative, out yes, out no, extra);
            yes.IsEnabled = false;
            box.TextChanged += delegate { yes.IsEnabled = TypedMatches(box.Text, expected); };
            DialogChoice result = DialogChoice.Negative;
            yes.Click += delegate { result = DialogChoice.Affirmative; w.DialogResult = true; };
            no.Click += delegate { result = DialogChoice.Negative; w.DialogResult = false; };
            w.Loaded += delegate { box.Focus(); };
            if (UsableOwner(owner)) { w.Owner = owner; w.WindowStartupLocation = WindowStartupLocation.CenterOwner; }
            else w.WindowStartupLocation = WindowStartupLocation.CenterScreen;
            w.ShowDialog();
            return result;
        }
        public static bool TypedMatches(string typed, string expected)
        {
            if (string.IsNullOrWhiteSpace(expected)) return false;
            return string.Equals((typed ?? "").Trim(), expected.Trim(), StringComparison.OrdinalIgnoreCase);
        }
        public static DialogChoice ShowModalMessageExternal(Window owner, string title, string message, DialogStyle style = DialogStyle.Affirmative)
        {
            LastModalTitle = title; LastModalMessage = message;
            if (AutoAnswer.HasValue) return AutoAnswer.Value;
            Button yes, no;
            Window w = BuildModal(title, message, style, out yes, out no);
            DialogChoice result = style == DialogStyle.Affirmative ? DialogChoice.Affirmative : DialogChoice.Negative;

            yes.Click += delegate { result = DialogChoice.Affirmative; w.DialogResult = true; };
            no.Click += delegate { result = style == DialogStyle.Affirmative ? DialogChoice.Affirmative : DialogChoice.Negative; w.DialogResult = false; };

            if (UsableOwner(owner)) { w.Owner = owner; w.WindowStartupLocation = WindowStartupLocation.CenterOwner; }
            else w.WindowStartupLocation = WindowStartupLocation.CenterScreen;

            w.ShowDialog();
            return result;
        }
    }
}
