using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Image = System.Drawing.Image;
using Bitmap = System.Drawing.Bitmap;
using System.IO;
using System.Security.Cryptography;
using Forms = System.Windows.Forms;

namespace Clenzy.App.Views;

internal sealed class StorageExplorer : UserControl
{
    private sealed record Entry(FileSystemInfo Info, long Bytes, List<Entry>? Children = null, string Group = "");
    private readonly ListBox _items = new() { SelectionMode = SelectionMode.Extended, BorderThickness = new Thickness(0) };
    private readonly TextBlock _status = new() { Margin = new Thickness(0, 10, 0, 0), TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly WrapPanel _bar = new() { Margin = new Thickness(0, 0, 0, 10) };
    private readonly Canvas _map = new() { Height = 112, ClipToBounds = true, Margin = new Thickness(0, 0, 0, 12) };
    private readonly int _mode;
    private readonly Stack<Entry> _parents = new();
    private CancellationTokenSource? _scan;
    private Entry? _current;
    private Entry? _root;
    private int _skipped;
    private static readonly HashSet<string> Photos = new(StringComparer.OrdinalIgnoreCase) { ".jpg", ".jpeg", ".png", ".bmp" };
    private static readonly HashSet<string> Videos = new(StringComparer.OrdinalIgnoreCase) { ".mov", ".mp4", ".mkv", ".avi", ".wmv" };

    public StorageExplorer(int mode, string? initialPath = null)
    {
        _mode = mode;
        _items.SetResourceReference(BackgroundProperty, "CardBrush");
        VirtualizingPanel.SetIsVirtualizing(_items, true);
        ScrollViewer.SetHorizontalScrollBarVisibility(_items, ScrollBarVisibility.Disabled);
        Button("Choose folder", () => { using var picker = new Forms.FolderBrowserDialog(); if (picker.ShowDialog() == Forms.DialogResult.OK) StartScan(picker.SelectedPath); });
        Button("Back", () => { if (_parents.TryPop(out var parent)) { _current = parent; RefreshItems(); } });
        if (mode is 2 or 3) Button("Select extra copies", SelectExtras);
        if (mode == 3) Button("Preview photo", () =>
        {
            if (_items.SelectedItems.Count != 1 || _items.SelectedItems[0] is not ListBoxItem { Tag: Entry photo } || !Photos.Contains(photo.Info.Extension))
            { _status.Text = "Select one photo to preview."; return; }
            try
            {
                using var input = File.OpenRead(photo.Info.FullName);
                using var image = Image.FromStream(input);
                using var preview = new Forms.Form { Text = photo.Info.Name, Width = 760, Height = 600 };
                preview.Controls.Add(new Forms.PictureBox { Image = image, Dock = Forms.DockStyle.Fill, SizeMode = Forms.PictureBoxSizeMode.Zoom });
                preview.ShowDialog();
            }
            catch (Exception ex) when (Unavailable(ex) || ex is ArgumentException or OutOfMemoryException) { _status.Text = "Preview unavailable."; }
        });
        Button("Recycle selected", RecycleSelected);
        Button("Refresh", () => { if (_root != null) StartScan(_root.Info.FullName); });
        Button("Show in Explorer", Reveal);
        _items.MouseDoubleClick += (_, _) =>
        {
            if (_items.SelectedItem is ListBoxItem { Tag: Entry item }) OpenEntry(item);
        };
        _items.KeyDown += (_, e) =>
        {
            if (e.Key == System.Windows.Input.Key.Enter && _items.SelectedItem is ListBoxItem { Tag: Entry item }) OpenEntry(item);
        };
        _map.SizeChanged += (_, _) => DrawMap();
        var layout = new DockPanel();
        DockPanel.SetDock(_bar, Dock.Top);
        DockPanel.SetDock(_map, Dock.Top);
        DockPanel.SetDock(_status, Dock.Bottom);
        layout.Children.Add(_bar);
        layout.Children.Add(_map);
        layout.Children.Add(_status);
        layout.Children.Add(_items);
        Content = layout;
        Loaded += (_, _) => StartScan(initialPath ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));
        Unloaded += (_, _) => _scan?.Cancel();
    }

    private void OpenEntry(Entry entry)
    {
        if (entry.Children == null) { Reveal(); return; }
        if (_current == null) return;
        _parents.Push(_current);
        _current = entry;
        RefreshItems();
    }

    private void Button(string label, Action action)
    {
        var button = new Button { Content = label, Margin = new Thickness(0, 0, 8, 6) };
        button.Click += (_, _) => action();
        _bar.Children.Add(button);
    }

    private static void Open(string target) => Process.Start(new ProcessStartInfo(target) { UseShellExecute = true })?.Dispose();
    internal static void OpenCloudFolders()
    {
        using var picker = new Forms.FolderBrowserDialog
        {
            Description = "Choose your synced folder to manage offline copies in Explorer.",
            SelectedPath = Environment.GetEnvironmentVariable("OneDrive") ?? ""
        };
        if (picker.ShowDialog() == Forms.DialogResult.OK) Open(picker.SelectedPath);
    }

    private void Reveal()
    {
        if (_items.SelectedItems.Count != 1) { _status.Text = "Select one file or folder."; return; }
        var entry = (Entry)((ListBoxItem)_items.SelectedItems[0]!).Tag!;
        Process.Start(new ProcessStartInfo("explorer.exe", "/select,\"" + entry.Info.FullName + "\"") { UseShellExecute = false })?.Dispose();
    }

    private static bool Unavailable(Exception e) => e is IOException or UnauthorizedAccessException or System.Security.SecurityException;
    private async void StartScan(string path)
    {
        _scan?.Cancel();
        using var operation = new CancellationTokenSource(); _scan = operation;
        _root = _current = null; _map.Children.Clear(); _parents.Clear(); _items.Items.Clear(); _status.Text = "Measuring " + path;
        try
        {
            int skipped = 0;
            var result = await Task.Run(() => Read(new DirectoryInfo(path), operation.Token, ref skipped));
            if (operation.IsCancellationRequested) return;
            _skipped = skipped; _root = _current = result;
        }
        catch (OperationCanceledException) { return; }
        catch (Exception e) when (Unavailable(e)) { if (!operation.IsCancellationRequested) _status.Text = e.Message; }
        finally { if (_scan == operation) _scan = null; }
        if (_root != null) RefreshItems();
    }

    private static Entry Read(DirectoryInfo dir, CancellationToken token, ref int skipped)
    {
        List<Entry> children = [];
        try
        {
            foreach (var info in dir.EnumerateFileSystemInfos())
            {
                token.ThrowIfCancellationRequested();
                try
                {
                    if ((info.Attributes & (FileAttributes.ReparsePoint | FileAttributes.Offline | FileAttributes.System)) != 0) { skipped++; continue; }
                    children.Add(info is DirectoryInfo folder ? Read(folder, token, ref skipped) : new Entry(info, ((FileInfo)info).Length));
                }
                catch (Exception e) when (Unavailable(e)) { skipped++; }
            }
        }
        catch (Exception e) when (Unavailable(e)) { skipped++; }
        return new(dir, children.Sum(c => c.Bytes), children);
    }

    private static IEnumerable<Entry> Files(Entry node) => node.Children == null ? [node] : node.Children.SelectMany(Files);
    private static string FormatBytes(long bytes) => bytes >= 1L << 30 ? $"{bytes / 1073741824d:N1} GB" : bytes >= 1L << 20 ? $"{bytes / 1048576d:N1} MB" : $"{bytes:N0} B";
    private async void RefreshItems()
    {
        if (_current == null) return;
        _scan?.Cancel();
        using var operation = new CancellationTokenSource(); _scan = operation;
        var folder = _current; int mode = _parents.Count > 0 ? 0 : _mode;
        _map.Visibility = mode == 0 ? Visibility.Visible : Visibility.Collapsed;
        DrawMap();
        _items.Items.Clear(); _status.Text = "Reading " + folder.Info.FullName;
        try
        {
            var rows = await Task.Run(() => Results(folder, mode, operation.Token));
            if (operation.IsCancellationRequested) return;
            foreach (var entry in rows)
            {
                var details = new DockPanel { LastChildFill = true };
                var size = new TextBlock { Text = FormatBytes(entry.Bytes), Width = 100, TextAlignment = TextAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
                DockPanel.SetDock(size, Dock.Right);
                details.Children.Add(size);
                var labels = new StackPanel();
                labels.Children.Add(new TextBlock { Text = entry.Info.Name, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis });
                var path = new TextBlock { Text = entry.Group.Length == 0 ? entry.Info.FullName : entry.Group + " · " + entry.Info.FullName,
                    FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis };
                path.SetResourceReference(TextBlock.ForegroundProperty, "SecondaryTextBrush");
                labels.Children.Add(path);
                details.Children.Add(labels);
                _items.Items.Add(new ListBoxItem { Content = details, Tag = entry, ToolTip = entry.Info.FullName,
                    Padding = new Thickness(14, 8, 14, 8), HorizontalContentAlignment = HorizontalAlignment.Stretch });
            }
            _status.Text = $"{folder.Info.FullName}   •   {FormatBytes(folder.Bytes)} measured   •   {rows.Length:N0} results   •   {_skipped:N0} skipped in scan";
        }
        catch (OperationCanceledException) { }
        finally { if (_scan == operation) _scan = null; }
    }

    private static Entry[] Results(Entry folder, int mode, CancellationToken token)
    {
        var files = Files(folder);
        if (mode is 2 or 3)
        {
            var candidates = mode == 2 ? files.Where(f => f.Bytes > 0).GroupBy(f => f.Bytes).Where(g => g.Count() > 1).SelectMany(g => g)
                : files.Where(f => Photos.Contains(f.Info.Extension));
            var groups = new Dictionary<string, List<Entry>>();
            foreach (var f in candidates)
            {
                token.ThrowIfCancellationRequested();
                try
                {
                    using var stream = File.OpenRead(f.Info.FullName);
                    string key;
                    if (mode == 2) key = Convert.ToHexString(SHA256.HashData(stream));
                    else
                    {
                        using var photo = Image.FromStream(stream);
                        using var thumb = new Bitmap(photo, 9, 8);
                        ulong signature = 0;
                        for (int y = 0; y < 8; y++)
                            for (int x = 0; x < 8; x++)
                                signature = (signature << 1) | (thumb.GetPixel(x, y).GetBrightness() > thumb.GetPixel(x + 1, y).GetBrightness() ? 1UL : 0UL);
                        key = signature.ToString("X16");
                    }
                    if (!groups.TryGetValue(key, out var list)) groups[key] = list = [];
                    list.Add(f);
                }
                catch (Exception e) when (Unavailable(e) || e is ArgumentException or OutOfMemoryException or System.Runtime.InteropServices.ExternalException) { }
            }
            return groups.Values.Where(g => g.Count > 1).SelectMany((g, i) => g.OrderByDescending(f => f.Bytes).ThenBy(f => f.Info.FullName).Select(f => f with { Group = $"Group {i + 1}" })).ToArray();
        }
        static IEnumerable<Entry> DeveloperFolders(Entry root)
        {
            foreach (var child in root.Children ?? [])
            {
                if (child.Children == null) continue;
                if (child.Info.Name is "node_modules" or ".nuget" or ".gradle" or ".m2" or ".cargo" or ".ollama" or ".venv") yield return child;
                else foreach (var nested in DeveloperFolders(child)) yield return nested;
            }
        }
        IEnumerable<Entry> result = mode switch { 1 => files.Where(f => f.Bytes >= 100L << 20 || f.Info.LastWriteTimeUtc < DateTime.UtcNow.AddYears(-1)), 4 => files.Where(f => Videos.Contains(f.Info.Extension)), 5 => DeveloperFolders(folder), _ => folder.Children ?? [] };
        return result.OrderByDescending(f => f.Bytes).ToArray();
    }

    private void DrawMap()
    {
        _map.Children.Clear();
        var entries = _current?.Children?.Where(e => e.Bytes > 0).OrderByDescending(e => e.Bytes).Take(40).ToArray();
        if (entries is not { Length: > 0 }) return;
        Color[] colors = [Color.FromRgb(18, 77, 66), Color.FromRgb(27, 68, 100), Color.FromRgb(66, 49, 99), Color.FromRgb(96, 62, 39)];
        Layout(0, entries.Length, new Rect(0, 0, _map.ActualWidth, _map.ActualHeight), entries.Sum(e => (double)e.Bytes));

        void Layout(int start, int end, Rect area, double bytes)
        {
            if (area.Width < 9 || area.Height < 9) return;
            if (end - start == 1)
            {
                var entry = entries[start];
                var tile = new Button { Width = area.Width - 4, Height = area.Height - 4,
                    Background = new SolidColorBrush(colors[start % colors.Length]), Foreground = Brushes.White, Padding = new Thickness(4, 0, 4, 0), MinHeight = 0, MinWidth = 0,
                    ToolTip = $"{entry.Info.Name} · {FormatBytes(entry.Bytes)}",
                    Content = area.Width > 90 && area.Height > 24 ? new TextBlock { Text = $"{entry.Info.Name}  ·  {FormatBytes(entry.Bytes)}", TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = area.Width - 14 } : null };
                tile.Resources["ControlHoverBrush"] = new SolidColorBrush(Color.FromRgb(40, 91, 108));
                tile.Resources["ControlPressedBrush"] = new SolidColorBrush(Color.FromRgb(25, 59, 73));
                System.Windows.Automation.AutomationProperties.SetName(tile, entry.Info.Name);
                tile.Click += (_, _) =>
                {
                    if (entry.Children != null) OpenEntry(entry);
                    else if (_items.Items.Cast<ListBoxItem>().FirstOrDefault(row => Equals(row.Tag, entry)) is { } row)
                    {
                        _items.SelectedItem = row;
                        _items.ScrollIntoView(row);
                    }
                };
                Canvas.SetLeft(tile, area.X);
                Canvas.SetTop(tile, area.Y);
                _map.Children.Add(tile);
                return;
            }
            int split = start + 1;
            double first = entries[start].Bytes;
            while (split < end - 1 && first + entries[split].Bytes / 2d < bytes / 2d) first += entries[split++].Bytes;
            var a = area; var b = area;
            if (area.Width >= area.Height) { a.Width = area.Width * first / bytes; b.X += a.Width; b.Width -= a.Width; }
            else { a.Height = area.Height * first / bytes; b.Y += a.Height; b.Height -= a.Height; }
            Layout(start, split, a, first); Layout(split, end, b, bytes - first);
        }
    }

    private void RecycleSelected()
    {
        var rows = _items.SelectedItems.Cast<ListBoxItem>().Select(r => (Entry)r.Tag!).ToArray();
        if (_root == null || rows.Length == 0 || rows.Any(e => e.Children != null))
        { _status.Text = "Select files to recycle."; return; }
        var all = _items.Items.Cast<ListBoxItem>().Select(r => (Entry)r.Tag!).ToArray();
        if (rows.Where(e => e.Group.Length > 0).GroupBy(e => e.Group).Any(g => all.Count(e => e.Group == g.Key) <= g.Count()))
        { _status.Text = "Keep at least one file in each group."; return; }
        if (Forms.MessageBox.Show($"Move {rows.Length} selected files to the Recycle Bin?", "Review selection", Forms.MessageBoxButtons.OKCancel) != Forms.DialogResult.OK) return;
        int skipped = 0;
        foreach (var row in rows)
        {
            try
            {
                var file = new FileInfo(row.Info.FullName);
                if (!file.Exists || file.Length != row.Bytes || file.LastWriteTimeUtc != row.Info.LastWriteTimeUtc ||
                    (file.Attributes & (FileAttributes.ReparsePoint | FileAttributes.System | FileAttributes.Offline)) != 0 ||
                    new DriveInfo(Path.GetPathRoot(file.FullName)!).DriveType != DriveType.Fixed) { skipped++; continue; }
                bool linked = false;
                for (var parent = file.Directory; parent != null; parent = parent.Parent)
                    if ((parent.Attributes & FileAttributes.ReparsePoint) != 0) { linked = true; break; }
                if (linked) { skipped++; continue; }
                Clenzy.Windows.RecoverableFiles.Recycle(file.FullName);
            }
            catch (OperationCanceledException) { break; }
            catch (Exception ex) when (Unavailable(ex)) { skipped++; }
        }
        if (skipped > 0) Forms.MessageBox.Show($"{skipped} changed or unavailable files were skipped.");
        StartScan(_root.Info.FullName);
    }

    private void SelectExtras()
    {
        if (_mode is not (2 or 3)) { _status.Text = "Choose Exact duplicates or Similar photos first."; return; }
        var keep = new HashSet<string>();
        foreach (ListBoxItem row in _items.Items) row.IsSelected = !keep.Add(((Entry)row.Tag!).Group);
        _items.Focus(); _status.Text = $"{_items.SelectedItems.Count} extra copies selected. One copy per group is kept.";
    }
}
