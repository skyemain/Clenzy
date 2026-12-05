using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Entry = Clenzy.App.Views.StorageExplorer.Entry;

namespace Clenzy.App.Views;

internal sealed class PcStorageMap : StackPanel
{
    private static readonly Color[] Colors =
    [
        Color.FromRgb(164, 224, 189), Color.FromRgb(145, 201, 227), Color.FromRgb(193, 176, 237),
        Color.FromRgb(226, 195, 146), Color.FromRgb(155, 200, 192)
    ];

    private readonly WrapPanel _path = new();
    private readonly Grid _tiles = new();
    private readonly StackPanel _rows = new();
    private readonly TextBlock _status = new() { Margin = new Thickness(0, 8, 0, 0), TextWrapping = TextWrapping.Wrap };
    private readonly List<Entry> _trail = [];
    private CancellationTokenSource? _scan;
    private int _skipped;

    private readonly string _rootPath;
    internal Task ScanCompletion { get; private set; } = Task.CompletedTask;

    public PcStorageMap(string? rootPath = null)
    {
        _rootPath = rootPath ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        Children.Add(new TextBlock { Text = "Storage map", FontSize = 18, FontWeight = FontWeights.SemiBold });
        Children.Add(_path);
        var body = new Grid { Height = 180, Margin = new Thickness(0, 6, 0, 0) };
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1.6, GridUnitType.Star) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _tiles.ClipToBounds = true;
        body.Children.Add(_tiles);
        var list = new ScrollViewer { Content = _rows, Margin = new Thickness(14, 0, 0, 0), VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetColumn(list, 1);
        body.Children.Add(list);
        Children.Add(body);
        _status.SetResourceReference(TextBlock.ForegroundProperty, "SecondaryTextBrush");
        Children.Add(_status);
        Loaded += (_, _) => ScanCompletion = ScanAsync();
        Unloaded += (_, _) => _scan?.Cancel();
    }

    private async Task ScanAsync()
    {
        _scan?.Cancel();
        using var operation = new CancellationTokenSource();
        _scan = operation;
        _status.Text = "Measuring home folders…";
        try
        {
            int skipped = 0;
            var profile = new DirectoryInfo(_rootPath);
            var root = await Task.Run(() => StorageExplorer.Read(profile, operation.Token, ref skipped));
            if (operation.IsCancellationRequested) return;
            _skipped = skipped;
            _trail.Clear();
            _trail.Add(root);
            RenderFolder();
        }
        catch (OperationCanceledException) { }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        { if (!operation.IsCancellationRequested) _status.Text = "Home folders could not be measured."; }
        finally { if (_scan == operation) _scan = null; }
    }

    internal void VerifyDrillDown()
    {
        var root = _trail.Single();
        var nested = root.Children!.First(entry => entry.Children is { Count: > 0 });
        Open(nested);
        if (_trail.Count != 2 || _rows.Children.Count != nested.Children!.Count)
            throw new InvalidOperationException("Storage map did not display the selected folder.");
        _trail.RemoveAt(1);
        RenderFolder();
    }

    private void RenderFolder()
    {
        var folder = _trail[^1];
        _path.Children.Clear();
        _tiles.Children.Clear();
        _tiles.ColumnDefinitions.Clear();
        _rows.Children.Clear();
        for (int index = 0; index < _trail.Count; index++)
        {
            int depth = index;
            if (depth > 0) _path.Children.Add(new TextBlock { Text = "›", VerticalAlignment = VerticalAlignment.Center });
            var crumb = new Button { Content = depth == 0 ? "Home folders" : _trail[depth].Info.Name };
            crumb.SetResourceReference(StyleProperty, "LinkButton");
            crumb.Click += (_, _) =>
            {
                _trail.RemoveRange(depth + 1, _trail.Count - depth - 1);
                RenderFolder();
            };
            _path.Children.Add(crumb);
        }

        var entries = (folder.Children ?? []).OrderByDescending(entry => entry.Bytes).ToArray();
        var positive = entries.Where(entry => entry.Bytes > 0).ToArray();
        for (int index = 0; index < Math.Min(5, positive.Length); index++)
        {
            var entry = positive[index];
            AddTile(entry.Info.Name, entry.Bytes, Colors[index], () => Open(entry));
        }

        var remaining = positive.Skip(5).Sum(entry => entry.Bytes);
        if (remaining > 0) AddTile("Other", remaining, Color.FromRgb(182, 199, 193), null);

        foreach (var entry in entries)
        {
            var row = new Button { Content = $"{entry.Info.Name}  ·  {StorageExplorer.FormatBytes(entry.Bytes)}{(entry.Children != null ? "  ›" : "")}",
                ToolTip = entry.Info.FullName };
            row.SetResourceReference(StyleProperty, "FlatAction");
            row.Click += (_, _) => Open(entry);
            _rows.Children.Add(row);
        }

        _status.Text = $"{StorageExplorer.FormatBytes(folder.Bytes)} measured in {(folder == _trail[0] ? "Home folders" : folder.Info.Name)}"
            + (_skipped > 0 ? $" · {_skipped:N0} entries skipped in the home scan" : "");
    }

    private void AddTile(string name, long bytes, Color color, Action? open)
    {
        var tile = new Button { Content = new TextBlock { Text = name, TextTrimming = TextTrimming.CharacterEllipsis },
            Foreground = new SolidColorBrush(Color.FromRgb(14, 34, 27)), Background = new SolidColorBrush(color),
            ToolTip = $"{name} · {StorageExplorer.FormatBytes(bytes)}", Margin = new Thickness(0, 0, 3, 0),
            VerticalContentAlignment = VerticalAlignment.Top };
        tile.SetResourceReference(StyleProperty, "FlatAction");
        tile.Resources["CardHoverBrush"] = new SolidColorBrush(color);
        tile.Resources["AccentSoftBrush"] = new SolidColorBrush(color);
        System.Windows.Automation.AutomationProperties.SetName(tile, (string)tile.ToolTip);
        if (open != null) tile.Click += (_, _) => open();
        else tile.Focusable = false;
        Grid.SetColumn(tile, _tiles.ColumnDefinitions.Count);
        _tiles.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(bytes / 1024d, GridUnitType.Star) });
        _tiles.Children.Add(tile);
    }

    private void Open(Entry entry)
    {
        if (entry.Children != null)
        {
            _trail.Add(entry);
            RenderFolder();
            return;
        }
        _status.Text = $"{entry.Info.Name} · {StorageExplorer.FormatBytes(entry.Bytes)} · {Path.GetDirectoryName(entry.Info.FullName)}";
    }
}
