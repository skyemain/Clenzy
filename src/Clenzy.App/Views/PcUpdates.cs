using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;

namespace Clenzy.App.Views;

internal sealed class PcUpdates : UserControl
{
    private readonly StackPanel _results = new();
    private readonly TextBlock _status = new() { Margin = new Thickness(0, 10, 0, 10) };
    private readonly Button _refresh = new() { Content = "Check for updates" };

    public PcUpdates()
    {
        var layout = new DockPanel();
        var toolbar = new StackPanel { Orientation = Orientation.Horizontal };
        DockPanel.SetDock(toolbar, Dock.Top);
        toolbar.Children.Add(_refresh);
        var settings = new Button { Content = "Open Windows Update settings", Margin = new Thickness(8, 0, 0, 0) };
        settings.Click += (_, _) => Process.Start(new ProcessStartInfo("ms-settings:windowsupdate") { UseShellExecute = true })?.Dispose();
        toolbar.Children.Add(settings);
        layout.Children.Add(toolbar);
        DockPanel.SetDock(_status, Dock.Top);
        layout.Children.Add(_status);
        layout.Children.Add(new ScrollViewer { Content = _results, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        Content = layout;
        _refresh.Click += (_, _) => Scan();
        Loaded += (_, _) => Scan();
    }

    private async void Scan()
    {
        if (!_refresh.IsEnabled) return;
        _refresh.IsEnabled = false;
        _results.Children.Clear();
        _status.Text = "Checking Windows Update…";
        try
        {
            var titles = await Task.Run(ReadUpdates);
            _status.Text = titles.Length == 0 ? "Windows Update found no available software updates."
                : $"{titles.Length} available · Checked {DateTime.Now:t}";
            foreach (var title in titles)
            {
                var label = new TextBlock { Text = title, TextWrapping = TextWrapping.Wrap };
                var card = new Border { Child = label, CornerRadius = new CornerRadius(8), Padding = new Thickness(12), Margin = new Thickness(0, 0, 0, 6) };
                card.SetResourceReference(Border.BackgroundProperty, "CardBrush");
                _results.Children.Add(card);
            }
        }
        catch (Exception ex) when (ex is COMException or UnauthorizedAccessException or InvalidOperationException)
        { _status.Text = "Could not check for updates. Open Windows Update settings for details."; }
        finally { _refresh.IsEnabled = true; }
    }

    private static string[] ReadUpdates()
    {
        var type = Type.GetTypeFromProgID("Microsoft.Update.Session") ?? throw new InvalidOperationException();
        dynamic session = Activator.CreateInstance(type)!;
        try
        {
            dynamic searcher = session.CreateUpdateSearcher();
            try
            {
                dynamic result = searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'");
                if ((int)result.ResultCode != 2) throw new InvalidOperationException("Incomplete update search");
                dynamic updates = result.Updates;
                var titles = new List<string>();
                for (int i = 0; i < (int)updates.Count; i++) titles.Add((string)updates.Item(i).Title);
                return titles.ToArray();
            }
            finally { Marshal.FinalReleaseComObject(searcher); }
        }
        finally { Marshal.FinalReleaseComObject(session); }
    }
}
