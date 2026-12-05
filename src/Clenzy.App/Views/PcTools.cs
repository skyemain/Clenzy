using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;

namespace Clenzy.App.Views;

internal sealed class PcTools : UserControl
{
    private readonly StackPanel _sections = new();
    private static readonly Color Mint = Color.FromRgb(57, 230, 180);
    private static readonly Color Blue = Color.FromRgb(94, 200, 252);
    private static readonly Color Violet = Color.FromRgb(195, 151, 255);
    private static readonly Color Amber = Color.FromRgb(255, 181, 103);

    public PcTools(Action<string, int, string?> explore, Action maintenance, Action deepClean, Action updates)
    {
        Group("Cleanup", 2,
            ("Deep Clean", "Scan app caches and Windows cleanup locations", Mint, deepClean));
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

    private void Group(string title, int columns, params (string Title, string Description, Color Accent, Action Open)[] tools)
    {
        var heading = new TextBlock { Text = title, FontSize = 15, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 10, 0, 5) };
        _sections.Children.Add(heading);
        var cards = new UniformGrid { Columns = Math.Min(2, columns) };
        foreach (var tool in tools)
        {
            var content = new DockPanel();
            var arrow = Caption("›", "AccentBrush");
            arrow.FontSize = 19;
            arrow.VerticalAlignment = VerticalAlignment.Center;
            DockPanel.SetDock(arrow, Dock.Right);
            content.Children.Add(arrow);
            var labels = new StackPanel();
            labels.Children.Add(new TextBlock { Text = tool.Title, FontWeight = FontWeights.SemiBold, FontSize = 14 });
            labels.Children.Add(Caption(tool.Description, "SecondaryTextBrush"));
            content.Children.Add(labels);
            var card = new Button { Content = content, Margin = new Thickness(0, 0, 16, 0) };
            card.SetResourceReference(StyleProperty, "FlatAction");
            System.Windows.Automation.AutomationProperties.SetName(card, tool.Title);
            card.Click += (_, _) => tool.Open();
            cards.Children.Add(card);
        }
        _sections.Children.Add(cards);
        var rule = new Border { Height = 1, Margin = new Thickness(0, 4, 0, 2) };
        rule.SetResourceReference(Border.BackgroundProperty, "DividerBrush");
        _sections.Children.Add(rule);
    }

    private static TextBlock Caption(string text, string brush)
    {
        var label = new TextBlock { Text = text, FontSize = 12, Margin = new Thickness(0, 3, 0, 0) };
        label.SetResourceReference(TextBlock.ForegroundProperty, brush);
        return label;
    }
}
