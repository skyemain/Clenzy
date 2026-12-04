using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;

namespace Clenzy.App.Views;

internal sealed class PcOverview : UserControl
{
    private readonly StackPanel _sections = new();
    private static readonly Color Mint = Color.FromRgb(57, 230, 180);
    private static readonly Color Blue = Color.FromRgb(94, 200, 252);
    private static readonly Color Violet = Color.FromRgb(195, 151, 255);
    private static readonly Color Amber = Color.FromRgb(255, 181, 103);

    public PcOverview(Action<string, int, string?> explore, Action maintenance, Action home, Action updates)
    {
        var drive = new DriveInfo(Path.GetPathRoot(Environment.SystemDirectory)!);
        string available = "Storage unavailable";
        string capacity = "System drive";
        double used = 0;
        try
        {
            long total = drive.TotalSize;
            long free = drive.AvailableFreeSpace;
            available = $"{free / 1073741824d:N1} GB available";
            capacity = $"{(total - free) / 1073741824d:N1} GB used of {total / 1073741824d:N1} GB · {drive.Name}";
            used = 100d * (total - free) / Math.Max(1, total);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }

        var hero = new Grid();
        hero.ColumnDefinitions.Add(new ColumnDefinition());
        hero.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var disk = new StackPanel { Margin = new Thickness(4, 0, 24, 0) };
        disk.Children.Add(Caption("System storage", "AccentBrush"));
        disk.Children.Add(new TextBlock { Text = available, FontSize = 22, FontWeight = FontWeights.SemiBold });
        disk.Children.Add(Caption(capacity, "SecondaryTextBrush"));
        var meter = new ProgressBar { Height = 4, Value = used, Margin = new Thickness(0, 10, 0, 0) };
        meter.SetResourceReference(ForegroundProperty, "AccentBrush");
        meter.ToolTip = "Filled portion shows used space";
        disk.Children.Add(meter);
        disk.Children.Add(Caption($"{used:0}% used  ·  {100 - used:0}% available", "SecondaryTextBrush"));
        if (available == "Storage unavailable")
        {
            meter.Visibility = Visibility.Collapsed;
            disk.Children.RemoveAt(disk.Children.Count - 1);
        }
        hero.Children.Add(disk);
        var clean = new Button { Content = "Open Quick Clean", VerticalAlignment = VerticalAlignment.Center };
        clean.SetResourceReference(StyleProperty, "AccentButton");
        clean.Click += (_, _) => home();
        Grid.SetColumn(clean, 1);
        hero.Children.Add(clean);
        var surface = new Border { Child = hero, Padding = new Thickness(12), CornerRadius = new CornerRadius(17),
            BorderThickness = new Thickness(1), BorderBrush = new SolidColorBrush(Color.FromArgb(95, Mint.R, Mint.G, Mint.B)) };
        surface.SetResourceReference(Border.BackgroundProperty, "CardBrush");
        _sections.Children.Add(surface);

        AddPerformance();
        Group("Storage", 4,
            ("Storage map", "Browse folders by size", Mint, () => explore("Storage map", 0, null)),
            ("Developer storage", "Dependencies, caches and models", Mint, () => explore("Developer storage", 5, null)),
            ("Installed apps", "Find apps and inspect their folders", Blue, () => AppInventory.Show(null, path => explore("App storage", 0, path))),
            ("Cloud files", "Manage offline copies in Explorer", Blue, StorageExplorer.OpenCloudFolders));
        Group("Declutter", 4,
            ("Large & old files", "Review bulky or older files", Violet, () => explore("Large & old files", 1, null)),
            ("Duplicates", "Find exact copies", Violet, () => explore("Duplicates", 2, null)),
            ("Similar photos", "Compare visually matched photos", Violet, () => explore("Similar photos", 3, null)),
            ("Videos", "Find space used by video files", Violet, () => explore("Videos", 4, null)));
        Group("Maintenance", 2,
            ("Windows maintenance", "Review startup and Windows cleanup tools", Mint, maintenance),
            ("Recycle Bin", "Restore recently removed files", Amber, () => Process.Start(new ProcessStartInfo("shell:RecycleBinFolder") { UseShellExecute = true })?.Dispose()));

        Group("Security & updates", 2,
            ("Windows updates", "Check available system updates", Amber, updates),
            ("Windows Security", "Open protection settings", Blue, () => Process.Start(new ProcessStartInfo("windowsdefender:") { UseShellExecute = true })?.Dispose()));

        Content = new ScrollViewer { Content = _sections, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }

    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    [return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)]
    private static extern bool GetSystemTimes(out ulong idle, out ulong kernel, out ulong user);

    private void AddPerformance()
    {
        _sections.Children.Add(new TextBlock { Text = "Live performance", FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 10, 0, 5) });
        var cards = new UniformGrid { Columns = 3 };
        TextBlock Metric(string name, Color accent)
        {
            var stack = new StackPanel();
            stack.Children.Add(Caption(name, "SecondaryTextBrush"));
            var value = new TextBlock { Text = "—", FontSize = 17, FontWeight = FontWeights.SemiBold };
            stack.Children.Add(value);
            var card = new Border { Child = stack, Padding = new Thickness(10, 5, 10, 7),
                Margin = new Thickness(0, 0, 8, 0), CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1),
                BorderBrush = new SolidColorBrush(Color.FromArgb(110, accent.R, accent.G, accent.B)) };
            card.SetResourceReference(Border.BackgroundProperty, "CardBrush");
            cards.Children.Add(card);
            return value;
        }
        var cpu = Metric("CPU", Blue);
        var memory = Metric("Memory", Violet);
        var gpu = Metric("GPU", Mint);
        bool readingGpu = false;
        _sections.Children.Add(cards);
        ulong previousIdle = 0, previousTotal = 0;
        var ram = new Clenzy.Windows.WindowsMemoryCleaner();
        var timer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        async void Sample()
        {
            if (GetSystemTimes(out ulong idle, out ulong kernel, out ulong user))
            {
                ulong total = kernel + user;
                if (previousTotal > 0 && total > previousTotal && idle >= previousIdle)
                    cpu.Text = $"{Math.Clamp(1d - (double)(idle - previousIdle) / (total - previousTotal), 0d, 1d):P0}";
                previousIdle = idle;
                previousTotal = total;
            }
            try
            {
                var status = ram.GetStatus();
                memory.Text = $"{(status.TotalBytes - status.AvailableBytes) / 1073741824d:N1} / {status.TotalBytes / 1073741824d:N1} GB";

            }
            catch (System.ComponentModel.Win32Exception) { }
            if (readingGpu) return;
            readingGpu = true;
            try
            {
                var usage = await Task.Run(GpuUsage.Read);
                if (IsLoaded) gpu.Text = usage is double percent ? $"{percent:0}%" : "Unavailable";
            }
            finally { readingGpu = false; }
        }
        Loaded += (_, _) => { previousTotal = 0; Sample(); timer.Start(); };
        Unloaded += (_, _) => timer.Stop();
        timer.Tick += (_, _) => Sample();
    }

    private void Group(string title, int columns, params (string Title, string Description, Color Accent, Action Open)[] tools)
    {
        var heading = new TextBlock { Text = title, FontSize = 15, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 10, 0, 5) };
        _sections.Children.Add(heading);
        var cards = new UniformGrid { Columns = columns };
        foreach (var tool in tools)
        {
            var content = new StackPanel();
            content.Children.Add(new Border { Width = 17, Height = 2, CornerRadius = new CornerRadius(2),
                Background = new SolidColorBrush(tool.Accent), HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 0, 0, 4) });
            content.Children.Add(new TextBlock { Text = tool.Title, FontWeight = FontWeights.SemiBold, FontSize = 15 });
            var description = Caption(tool.Description, "SecondaryTextBrush");
            description.TextWrapping = TextWrapping.Wrap;
            content.Children.Add(description);
            var card = new Button { Content = content, HorizontalContentAlignment = HorizontalAlignment.Stretch,
                Padding = new Thickness(9), MinHeight = 56, Margin = new Thickness(0, 0, 8, 5),
                BorderBrush = new SolidColorBrush(Color.FromArgb(115, tool.Accent.R, tool.Accent.G, tool.Accent.B)) };
            card.SetResourceReference(BackgroundProperty, "CardBrush");
            System.Windows.Automation.AutomationProperties.SetName(card, tool.Title);
            card.Click += (_, _) => tool.Open();
            cards.Children.Add(card);
        }
        _sections.Children.Add(cards);
    }

    private static TextBlock Caption(string text, string brush)
    {
        var label = new TextBlock { Text = text, FontSize = 12, Margin = new Thickness(0, 3, 0, 0) };
        label.SetResourceReference(TextBlock.ForegroundProperty, brush);
        return label;
    }
}
