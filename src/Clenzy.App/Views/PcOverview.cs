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

    public PcOverview(Action<string, int, string?> explore, Action maintenance, Action home)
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
        disk.Children.Add(new TextBlock { Text = available, FontSize = 32, FontWeight = FontWeights.SemiBold });
        disk.Children.Add(Caption(capacity, "SecondaryTextBrush"));
        var meter = new ProgressBar { Height = 6, Value = used, Margin = new Thickness(0, 10, 0, 0) };
        meter.SetResourceReference(ForegroundProperty, "AccentBrush");
        disk.Children.Add(meter);
        hero.Children.Add(disk);
        var clean = new Button { Content = "Open Quick Clean", VerticalAlignment = VerticalAlignment.Center };
        clean.SetResourceReference(StyleProperty, "AccentButton");
        clean.Click += (_, _) => home();
        Grid.SetColumn(clean, 1);
        hero.Children.Add(clean);
        var surface = new Border { Child = hero, Padding = new Thickness(20), CornerRadius = new CornerRadius(17),
            BorderThickness = new Thickness(1), BorderBrush = new SolidColorBrush(Color.FromArgb(95, Mint.R, Mint.G, Mint.B)) };
        surface.SetResourceReference(Border.BackgroundProperty, "CardBrush");
        _sections.Children.Add(surface);

        var power = System.Windows.Forms.SystemInformation.PowerStatus;
        var battery = power.BatteryChargeStatus.HasFlag(System.Windows.Forms.BatteryChargeStatus.NoSystemBattery) ? "Desktop power" :
            power.BatteryLifePercent >= 0 && power.BatteryLifePercent <= 1 ? $"{power.BatteryLifePercent:P0}" : "Unavailable";
        Group("PC status", 2,
            ("Battery", battery, Mint, () => Process.Start(new ProcessStartInfo("ms-settings:batterysaver") { UseShellExecute = true })?.Dispose()),
            ("Performance", "Open Task Manager", Violet, () => Process.Start(new ProcessStartInfo("taskmgr.exe") { UseShellExecute = true })?.Dispose()));

        Group("Security & updates", 2,
            ("Windows updates", "Check available system updates", Amber, () => { using var updates = new PcUpdates(); updates.ShowDialog(); }),
            ("Windows Security", "Open protection settings", Blue, () => Process.Start(new ProcessStartInfo("windowsdefender:") { UseShellExecute = true })?.Dispose()));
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

        Content = new ScrollViewer { Content = _sections, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }

    private void Group(string title, int columns, params (string Title, string Description, Color Accent, Action Open)[] tools)
    {
        var heading = new TextBlock { Text = title, FontSize = 15, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 18, 0, 7) };
        _sections.Children.Add(heading);
        var cards = new UniformGrid { Columns = columns };
        foreach (var tool in tools)
        {
            var content = new StackPanel();
            content.Children.Add(new Border { Width = 24, Height = 3, CornerRadius = new CornerRadius(2),
                Background = new SolidColorBrush(tool.Accent), HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 0, 0, 9) });
            content.Children.Add(new TextBlock { Text = tool.Title, FontWeight = FontWeights.SemiBold, FontSize = 15 });
            var description = Caption(tool.Description, "SecondaryTextBrush");
            description.TextWrapping = TextWrapping.Wrap;
            content.Children.Add(description);
            var card = new Button { Content = content, HorizontalContentAlignment = HorizontalAlignment.Stretch,
                Padding = new Thickness(14), MinHeight = 90, Margin = new Thickness(0, 0, 8, 5),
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
