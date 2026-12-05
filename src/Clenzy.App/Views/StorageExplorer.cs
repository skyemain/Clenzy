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
    internal sealed record Entry(FileSystemInfo Info, long Bytes, List<Entry>? Children = null, string Group = "");
    private readonly ListBox _items = new() { SelectionMode = SelectionMode.Extended, BorderThickness = new Thickness(0) };
    private readonly TextBlock _status = new() { Margin = new Thickness(0, 10, 0, 0), TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly WrapPanel _bar = new() { Margin = new Thickness(0, 0, 0, 10) };
    private readonly StackPanel _map = new() { Margin = new Thickness(0, 0, 0, 12) };
    private readonly TextBlock _selection = new() { Margin = new Thickness(0, 7, 12, 0) };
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
        _items.Background = Brushes.Transparent;
        _items.SetResourceReference(ForegroundProperty, "TextBrush");
        VirtualizingPanel.SetIsVirtualizing(_items, true);
        ScrollViewer.SetHorizontalScrollBarVisibility(_items, ScrollBarVisibility.Disabled);
        Button("Choose folder", () => { using var picker = new Forms.FolderBrowserDialog(); if (picker.ShowDialog() == Forms.DialogResult.OK) StartScan(picker.SelectedPath); });
        if (mode is 0 or 5) Button("Parent folder", () => { if (_parents.TryPop(out var parent)) { _current = parent; RefreshItems(); } });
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
        var footer = new DockPanel();
        var recycle = new Button { Content = "Move to Recycle Bin", IsEnabled = false };
        recycle.Click += (_, _) => RecycleSelected();
        DockPanel.SetDock(recycle, Dock.Right);
        footer.Children.Add(recycle);
        footer.Children.Add(_selection);
        _selection.Text = "Select files to review";
        _items.SelectionChanged += (_, _) =>
        {
            var selected = _items.SelectedItems.Cast<ListBoxItem>().Select(item => (Entry)item.Tag!).ToArray();
            recycle.IsEnabled = selected.Length > 0 && selected.All(entry => entry.Children == null);
            _selection.Text = selected.Length == 0 ? "Select files to review"
                : $"{selected.Length:N0} selected · {FormatBytes(selected.Sum(entry => entry.Bytes))}";
        };
        var layout = new DockPanel();
        DockPanel.SetDock(_bar, Dock.Top);
        DockPanel.SetDock(_map, Dock.Top);
        DockPanel.SetDock(_status, Dock.Bottom);
        layout.Children.Add(_bar);
        layout.Children.Add(_map);
        layout.Children.Add(_status);
        DockPanel.SetDock(footer, Dock.Bottom);
        layout.Children.Add(footer);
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
        button.SetResourceReference(StyleProperty, "FlatAction");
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

    internal static Entry Read(DirectoryInfo dir, CancellationToken token, ref int skipped)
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
    internal static string FormatBytes(long bytes) => bytes >= 1L << 30 ? $"{bytes / 1073741824d:N1} GB" : bytes >= 1L << 20 ? $"{bytes / 1048576d:N1} MB" : $"{bytes:N0} B";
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
                size.SetResourceReference(TextBlock.ForegroundProperty, "TextBrush");
                details.Children.Add(size);
                var labels = new StackPanel();
                var name = new TextBlock { Text = entry.Info.Name, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis };
                name.SetResourceReference(TextBlock.ForegroundProperty, "TextBrush");
                labels.Children.Add(name);
                var path = new TextBlock { Text = entry.Group.Length == 0 ? Path.GetDirectoryName(entry.Info.FullName) : entry.Group + " · " + Path.GetDirectoryName(entry.Info.FullName),
                    FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis };
                path.SetResourceReference(TextBlock.ForegroundProperty, "SecondaryTextBrush");
                labels.Children.Add(path);
                details.Children.Add(labels);
                var row = new ListBoxItem { Tag = entry, ToolTip = entry.Info.FullName,
                    Padding = new Thickness(0), HorizontalContentAlignment = HorizontalAlignment.Stretch };
                if (entry.Children == null)
                {
                    var check = new CheckBox { Margin = new Thickness(0, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center };
                    System.Windows.Automation.AutomationProperties.SetName(check, $"Select {entry.Info.Name}");
                    check.SetBinding(System.Windows.Controls.Primitives.ToggleButton.IsCheckedProperty,
                        new System.Windows.Data.Binding(nameof(ListBoxItem.IsSelected)) { Source = row, Mode = System.Windows.Data.BindingMode.TwoWay });
                    DockPanel.SetDock(check, Dock.Left);
                    details.Children.Insert(0, check);
                }
                var panel = new Border { Child = details, CornerRadius = new CornerRadius(7),
                    Margin = new Thickness(2), Padding = new Thickness(10, 6, 10, 6) };
                panel.SetResourceReference(Border.BorderBrushProperty, "DividerBrush");
                panel.BorderThickness = new Thickness(0, 0, 0, 1);
                row.Selected += (_, _) => panel.SetResourceReference(Border.BackgroundProperty, "AccentSoftBrush");
                row.Unselected += (_, _) => panel.Background = Brushes.Transparent;
                row.Content = panel;
                _items.Items.Add(row);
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
                : files.Where(f => Photos.Contains(f.Info.Extension) && f.Bytes >= 16 * 1024 && !f.Info.FullName.Contains("\\AppData\\", StringComparison.OrdinalIgnoreCase));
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
        if (_current is not { Bytes: > 0, Children: { } children } current) return;
        var entries = children.Where(e => e.Bytes > 0).OrderByDescending(e => e.Bytes).Take(4);
        foreach (var entry in entries)
        {
            double share = (double)entry.Bytes / current.Bytes;
            var meter = new ProgressBar { Height = 4, Maximum = 100, Value = share * 100, Margin = new Thickness(0, 4, 0, 0) };
            meter.SetResourceReference(ForegroundProperty, "AccentBrush");
            var label = new TextBlock { Text = $"{entry.Info.Name}  ·  {FormatBytes(entry.Bytes)}  ·  {share:P1}", TextTrimming = TextTrimming.CharacterEllipsis };
            var content = new StackPanel();
            content.Children.Add(label);
            content.Children.Add(meter);
            var button = new Button { Content = content, ToolTip = entry.Info.FullName, Margin = new Thickness(0, 0, 0, 4), Padding = new Thickness(8, 4, 8, 4), MinHeight = 30 };
            button.SetResourceReference(StyleProperty, "FlatAction");
            button.Click += (_, _) =>
            {
                if (entry.Children != null) OpenEntry(entry);
                else if (_items.Items.Cast<ListBoxItem>().FirstOrDefault(row => Equals(row.Tag, entry)) is { } row)
                {
                    _items.SelectedItem = row;
                    _items.ScrollIntoView(row);
                }
            };
            _map.Children.Add(button);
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
