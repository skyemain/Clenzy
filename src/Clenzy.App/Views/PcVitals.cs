using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;

namespace Clenzy.App.Views;

internal sealed class PcVitals : UserControl
{
    private readonly StackPanel _sections = new();
    private static readonly Color GpuBlue = Color.FromRgb(137, 167, 255);
    private static readonly Color Blue = Color.FromRgb(94, 200, 252);
    private static readonly Color Violet = Color.FromRgb(195, 151, 255);

    public PcVitals()
    {
        var drive = new DriveInfo(Path.GetPathRoot(Environment.SystemDirectory)!);
        string available = "Storage unavailable";
        string capacity = "System drive";
        double used = 0;
        bool? lowSpace = null;
        try
        {
            long total = drive.TotalSize;
            long free = drive.AvailableFreeSpace;
            available = $"{free / 1073741824d:N1} GB available";
            capacity = $"{(total - free) / 1073741824d:N1} GB used of {total / 1073741824d:N1} GB · {drive.Name}";
            lowSpace = free < Math.Min(10L << 30, total / 10);
            used = 100d * (total - free) / Math.Max(1, total);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }

        var heading = new DockPanel();
        var summary = new StackPanel();
        summary.Children.Add(Caption($"System storage · {drive.Name}", "SecondaryTextBrush"));
        summary.Children.Add(new TextBlock { Text = available, FontSize = 32, FontWeight = FontWeights.SemiBold });
        var assessment = lowSpace switch
        {
            true => "Storage is running low.",
            false => "Storage looks healthy.",
            _ => "Windows did not report drive capacity."
        };
        summary.Children.Add(Caption(assessment, lowSpace == true ? "WarningBrush" : "SecondaryTextBrush"));
        heading.Children.Add(summary);
        _sections.Children.Add(heading);
        _sections.Children.Add(new ProgressBar { Height = 8, Maximum = 100, Value = used, Margin = new Thickness(0, 9, 0, 5),
            Visibility = available == "Storage unavailable" ? Visibility.Collapsed : Visibility.Visible, ToolTip = "Used share of the system drive" });
        _sections.Children.Add(Caption(capacity, "SecondaryTextBrush"));
        Divider();
        AddPerformance();
        Content = _sections;
    }

    private void Divider()
    {
        var line = new Border { Height = 1, Margin = new Thickness(0, 14, 0, 14) };
        line.SetResourceReference(Border.BackgroundProperty, "DividerBrush");
        _sections.Children.Add(line);
    }

    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    [return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)]
    private static extern bool GetSystemTimes(out ulong idle, out ulong kernel, out ulong user);

    private void AddPerformance()
    {
        _sections.Children.Add(new TextBlock { Text = "Live performance", FontWeight = FontWeights.SemiBold, FontSize = 18, Margin = new Thickness(0, 0, 0, 5) });
        var cards = new UniformGrid { Columns = 3 };
        (TextBlock Value, TrendLine Trend) Metric(string name, Color accent)
        {
            var stack = new StackPanel();
            stack.Children.Add(Caption(name, "SecondaryTextBrush"));
            var value = new TextBlock { Text = "—", FontSize = 17, FontWeight = FontWeights.SemiBold };
            stack.Children.Add(value);
            value.Foreground = new SolidColorBrush(ThemeManager.IsDark ? accent : Color.FromRgb(28, 79, 150));
            var trend = new TrendLine(accent) { Height = 26, Margin = new Thickness(0, 4, 0, 0) };
            stack.Children.Add(trend);
            var card = new Border { Child = stack, CornerRadius = new CornerRadius(9), Padding = new Thickness(12, 5, 12, 6),
                Margin = new Thickness(0, 0, 8, 0), BorderThickness = new Thickness(1) };
            card.SetResourceReference(Border.BackgroundProperty, "CardBrush");
            card.SetResourceReference(Border.BorderBrushProperty, "DividerBrush");
            cards.Children.Add(card);
            return (value, trend);
        }
        var cpu = Metric("CPU", Blue);
        var memory = Metric("Memory", Violet);
        var gpu = Metric("GPU", GpuBlue);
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
                {
                    var load = Math.Clamp(1d - (double)(idle - previousIdle) / (total - previousTotal), 0d, 1d);
                    cpu.Value.Text = $"{load:P0}";
                    cpu.Trend.Add(load);
                }
                previousIdle = idle;
                previousTotal = total;
            }
            try
            {
                var status = ram.GetStatus();
                memory.Value.Text = $"{(status.TotalBytes - status.AvailableBytes) / 1073741824d:N1} / {status.TotalBytes / 1073741824d:N1} GB";
                memory.Trend.Add((status.TotalBytes - status.AvailableBytes) / (double)Math.Max(1L, status.TotalBytes));
            }
            catch (System.ComponentModel.Win32Exception) { }
            if (readingGpu) return;
            readingGpu = true;
            try
            {
                var usage = await Task.Run(GpuUsage.Read);
                if (IsLoaded)
                {
                    gpu.Value.Text = usage is double percent ? $"{percent:0}%" : "Unavailable";
                    gpu.Trend.Add(usage / 100);
                }
            }
            finally { readingGpu = false; }
        }
        Loaded += (_, _) => { previousTotal = 0; Sample(); timer.Start(); };
        Unloaded += (_, _) => timer.Stop();
        timer.Tick += (_, _) => Sample();
    }

    private sealed class TrendLine(Color color) : FrameworkElement
    {
        private readonly Queue<double?> _samples = new();

        public void Add(double? sample)
        {
            _samples.Enqueue(sample);
            if (_samples.Count > 32) _samples.Dequeue();
            InvalidateVisual();
        }

        protected override void OnRender(DrawingContext context)
        {
            var pen = new Pen(new SolidColorBrush(ThemeManager.IsDark ? color : Color.FromRgb(28, 79, 150)), 1.6);
            Point? previous = null;
            int index = 32 - _samples.Count;
            foreach (var sample in _samples)
            {
                Point? next = sample is double value
                    ? new Point(ActualWidth * index / 31, (ActualHeight - 3) * (1 - Math.Clamp(value, 0, 1)) + 1)
                    : null;
                if (previous is Point from && next is Point to) context.DrawLine(pen, from, to);
                previous = next;
                index++;
            }
        }
    }

    private static TextBlock Caption(string text, string brush)
    {
        var label = new TextBlock { Text = text, FontSize = 12, Margin = new Thickness(0, 3, 0, 0) };
        label.SetResourceReference(TextBlock.ForegroundProperty, brush);
        return label;
    }
}
