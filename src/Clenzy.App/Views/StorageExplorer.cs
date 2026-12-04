using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Security.Cryptography;
using Forms = System.Windows.Forms;

namespace Clenzy.App.Views;

internal sealed class StorageExplorer : Forms.Form
{
    private sealed record Entry(FileSystemInfo Info, long Bytes, List<Entry>? Children = null, string Group = "");
    private readonly Forms.ListView _items = new() { Dock = Forms.DockStyle.Fill, View = Forms.View.Details, FullRowSelect = true, MultiSelect = true };
    private readonly Forms.ComboBox _mode = new() { DropDownStyle = Forms.ComboBoxStyle.DropDownList, Width = 150 };
    private readonly Forms.Label _status = new() { Dock = Forms.DockStyle.Bottom, Height = 32 };
    private readonly Forms.FlowLayoutPanel _bar = new() { Dock = Forms.DockStyle.Top, Height = 68, AutoSize = true };
    private readonly Forms.Panel _map = new() { Dock = Forms.DockStyle.Top, Height = 145 };
    private readonly List<(Rectangle Area, Entry Entry)> _tiles = [];
    private readonly Stack<Entry> _parents = new();
    private CancellationTokenSource? _scan;
    private Entry? _current;
    private Entry? _root;
    private int _skipped;
    private static readonly HashSet<string> Photos = new(StringComparer.OrdinalIgnoreCase) { ".jpg", ".jpeg", ".png", ".bmp" };
    private static readonly HashSet<string> Videos = new(StringComparer.OrdinalIgnoreCase) { ".mov", ".mp4", ".mkv", ".avi", ".wmv" };

    public StorageExplorer()
    {
        Text = "Storage overview"; Width = 1100; Height = 700;
        StartPosition = Forms.FormStartPosition.CenterParent;
        _items.Columns.Add("Name", 255); _items.Columns.Add("Size", 100);
        _items.Columns.Add("Share / group", 140); _items.Columns.Add("Location", 540);
        _mode.Items.AddRange(["Folders", "Large or old files", "Exact duplicates", "Similar photos", "Videos", "Developer folders"]);
        _mode.SelectedIndex = 0;
        _bar.Controls.Add(_mode);
        Button("Choose folder", () => { using var picker = new Forms.FolderBrowserDialog(); if (picker.ShowDialog(this) == Forms.DialogResult.OK) StartScan(picker.SelectedPath); });
        Button("Back", () => { if (_parents.TryPop(out var parent)) { _current = parent; RefreshItems(); } });
        Button("Select extra copies", SelectExtras);
        Button("Preview photo", () =>
        {
            if (_items.SelectedItems.Count != 1 || _items.SelectedItems[0].Tag is not Entry photo || !Photos.Contains(photo.Info.Extension))
            { _status.Text = "Select one photo to preview."; return; }
            try
            {
                using var input = File.OpenRead(photo.Info.FullName);
                using var image = Image.FromStream(input);
                using var preview = new Forms.Form { Text = photo.Info.Name, Width = 760, Height = 600 };
                preview.Controls.Add(new Forms.PictureBox { Image = image, Dock = Forms.DockStyle.Fill, SizeMode = Forms.PictureBoxSizeMode.Zoom });
                preview.ShowDialog(this);
            }
            catch (Exception ex) when (Unavailable(ex) || ex is ArgumentException or OutOfMemoryException) { _status.Text = "Preview unavailable."; }
        });
        Button("Recycle selected", RecycleSelected);
        Button("Refresh", () => { if (_root != null) StartScan(_root.Info.FullName); });
        Button("Show in Explorer", Reveal);
        Button("Recycle Bin", () => Open("shell:RecycleBinFolder"));
        Button("Updates and security", () => { using var view = new PcUpdates(); view.ShowDialog(this); });
        Button("Installed apps", () => AppInventory.Show(this, StartScan));
        Button("Cloud files", OpenCloudFolders);
        _mode.SelectedIndexChanged += (_, _) => RefreshItems();
        _items.DoubleClick += (_, _) => { if (_items.SelectedItems.Count == 0) return; var item = (Entry)_items.SelectedItems[0].Tag!; if (item.Children != null && _current != null) { _parents.Push(_current); _current = item; if (_mode.SelectedIndex != 0) _mode.SelectedIndex = 0; else RefreshItems(); } else Reveal(); };
        _map.Paint += (_, e) => DrawMap(e.Graphics);
        _map.Resize += (_, _) => _map.Invalidate();
        _map.MouseClick += (_, e) =>
        {
            foreach (var tile in _tiles.Where(t => t.Area.Contains(e.Location)))
            {
                if (tile.Entry.Children != null && _current != null)
                {
                    _parents.Push(_current); _current = tile.Entry; RefreshItems();
                }
                else
                {
                    foreach (Forms.ListViewItem row in _items.Items)
                        if (Equals(row.Tag, tile.Entry)) { row.Selected = true; row.EnsureVisible(); break; }
                }
                break;
            }
        };
        if (ThemeManager.IsDark)
        {
            BackColor = Color.FromArgb(15, 28, 25);
            ForeColor = Color.FromArgb(225, 255, 246);
            _items.BackColor = Color.FromArgb(22, 39, 34);
            _items.ForeColor = ForeColor;
            foreach (Forms.Control control in _bar.Controls)
            {
                control.BackColor = _items.BackColor;
                control.ForeColor = ForeColor;
                if (control is Forms.Button button) button.FlatStyle = Forms.FlatStyle.Flat;
            }
        }
        Controls.Add(_items); Controls.Add(_map); Controls.Add(_status); Controls.Add(_bar);
        Disposed += (_, _) => _scan?.Cancel();
        Shown += (_, _) => StartScan(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));
    }

    private void Button(string label, Action action)
    {
        var button = new Forms.Button { Text = label, AutoSize = true };
        button.Click += (_, _) => action(); _bar.Controls.Add(button);
    }

    private static void Open(string target) => Process.Start(new ProcessStartInfo(target) { UseShellExecute = true })?.Dispose();
    private void OpenCloudFolders()
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var paths = new[] { Environment.GetEnvironmentVariable("OneDrive"), Environment.GetEnvironmentVariable("OneDriveConsumer"),
            Environment.GetEnvironmentVariable("OneDriveCommercial"), Path.Combine(home, "Dropbox"), Path.Combine(home, "Google Drive") }
            .OfType<string>().Where(Directory.Exists).Distinct(StringComparer.OrdinalIgnoreCase);
        var menu = new Forms.ContextMenuStrip();
        menu.Closed += (_, _) => BeginInvoke(new Action(menu.Dispose));
        foreach (var path in paths) menu.Items.Add(Path.GetFileName(path), null, (_, _) => Open(path));
        menu.Items.Add("Choose another cloud folder…", null, (_, _) =>
        {
            using var picker = new Forms.FolderBrowserDialog();
            if (picker.ShowDialog(this) == Forms.DialogResult.OK) Open(picker.SelectedPath);
        });
        _status.Text = "In Explorer, right-click a synced item and choose the provider’s online-only or free-up-space action.";
        menu.Show(Forms.Cursor.Position);
    }

    private void Reveal()
    {
        if (_items.SelectedItems.Count != 1) { _status.Text = "Select one file or folder."; return; }
        var entry = (Entry)_items.SelectedItems[0].Tag!;
        Process.Start(new ProcessStartInfo("explorer.exe", "/select,\"" + entry.Info.FullName + "\"") { UseShellExecute = false })?.Dispose();
    }

    private static bool Unavailable(Exception e) => e is IOException or UnauthorizedAccessException or System.Security.SecurityException;
    private async void StartScan(string path)
    {
        _scan?.Cancel();
        using var operation = new CancellationTokenSource(); _scan = operation;
        _root = _current = null; _parents.Clear(); _items.Items.Clear(); _status.Text = "Measuring " + path;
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
        var folder = _current; int mode = _mode.SelectedIndex;
        _map.Visible = mode == 0;
        _map.Invalidate();
        _items.Items.Clear(); _status.Text = "Reading " + folder.Info.FullName;
        try
        {
            var rows = await Task.Run(() => Results(folder, mode, operation.Token));
            if (operation.IsCancellationRequested) return;
            _items.BeginUpdate();
            try
            {
                foreach (var e in rows)
                    _items.Items.Add(new Forms.ListViewItem([e.Info.Name, FormatBytes(e.Bytes), e.Group.Length > 0 ? e.Group : $"{(double)e.Bytes / Math.Max(1, folder.Bytes):P1}", e.Info.FullName]) { Tag = e });
            }
            finally { _items.EndUpdate(); }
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

    private void DrawMap(Graphics graphics)
    {
        _tiles.Clear();
        var entries = _current?.Children?.Where(e => e.Bytes > 0).OrderByDescending(e => e.Bytes).ToArray();
        if (entries == null || entries.Length == 0) return;
        Layout(0, entries.Length, _map.ClientRectangle, entries.Sum(e => (double)e.Bytes));

        void Layout(int start, int end, Rectangle area, double bytes)
        {
            if (area.Width < 2 || area.Height < 2) return;
            if (end - start == 1)
            {
                var entry = entries[start];
                area.Inflate(-1, -1);
                Color[] colors = [Color.LightSeaGreen, Color.SkyBlue, Color.Plum, Color.SandyBrown];
                using var brush = new SolidBrush(colors[start % colors.Length]);
                graphics.FillRectangle(brush, area);
                if (area.Width > 48 && area.Height > 20)
                    Forms.TextRenderer.DrawText(graphics, entry.Info.Name, Font, area, Color.Black, Forms.TextFormatFlags.EndEllipsis | Forms.TextFormatFlags.VerticalCenter);
                _tiles.Add((area, entry)); return;
            }
            int split = start + 1;
            double first = entries[start].Bytes;
            while (split < end - 1 && first + entries[split].Bytes / 2d < bytes / 2d) first += entries[split++].Bytes;
            var a = area; var b = area;
            if (area.Width >= area.Height) { a.Width = (int)Math.Round(area.Width * first / bytes); b.X += a.Width; b.Width -= a.Width; }
            else { a.Height = (int)Math.Round(area.Height * first / bytes); b.Y += a.Height; b.Height -= a.Height; }
            Layout(start, split, a, first); Layout(split, end, b, bytes - first);
        }
    }

    private void RecycleSelected()
    {
        var rows = _items.SelectedItems.Cast<Forms.ListViewItem>().Select(r => (Entry)r.Tag!).ToArray();
        if (_root == null || rows.Length == 0 || rows.Any(e => e.Children != null))
        { _status.Text = "Select files to recycle."; return; }
        var all = _items.Items.Cast<Forms.ListViewItem>().Select(r => (Entry)r.Tag!).ToArray();
        if (rows.Where(e => e.Group.Length > 0).GroupBy(e => e.Group).Any(g => all.Count(e => e.Group == g.Key) <= g.Count()))
        { _status.Text = "Keep at least one file in each group."; return; }
        if (Forms.MessageBox.Show(this, $"Move {rows.Length} selected files to the Recycle Bin?", "Review selection", Forms.MessageBoxButtons.OKCancel) != Forms.DialogResult.OK) return;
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
        if (skipped > 0) Forms.MessageBox.Show(this, $"{skipped} changed or unavailable files were skipped.");
        StartScan(_root.Info.FullName);
    }

    private void SelectExtras()
    {
        if (_mode.SelectedIndex is not (2 or 3)) { _status.Text = "Choose Exact duplicates or Similar photos first."; return; }
        var keep = new HashSet<string>();
        foreach (Forms.ListViewItem row in _items.Items) row.Selected = !keep.Add(((Entry)row.Tag!).Group);
        _items.Focus(); _status.Text = $"{_items.SelectedItems.Count} extra copies selected. One copy per group is kept.";
    }
}
