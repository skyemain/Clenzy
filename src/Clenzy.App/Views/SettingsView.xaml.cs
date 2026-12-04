using System.Windows.Controls;
using System.Windows;
using Clenzy.App.Services;

namespace Clenzy.App.Views;

public partial class SettingsView : UserControl
{
    public SettingsView()
    {
        InitializeComponent();
        Loaded += async (_, _) => await Refresh(false);
    }
    private Version? _available;
    private async void CheckUpdate(object sender, RoutedEventArgs e) => await Refresh(true);
    private async Task Refresh(bool manual)
    {
        CheckUpdates.IsEnabled = false;
        try
        {
            _available = await WindowsUpdates.Check(manual);
            DownloadUpdate.Visibility = LaterUpdate.Visibility = _available == null ? Visibility.Collapsed : Visibility.Visible;
            DownloadUpdate.Content = $"Download {_available}";
            UpdateStatus.Text = manual && _available == null ? "Up to date" : "";
        }
        catch (Exception e) when (e is System.Net.Http.HttpRequestException or OperationCanceledException or System.IO.IOException or UnauthorizedAccessException or System.Text.Json.JsonException)
        { UpdateStatus.Text = "Could not check for updates."; }
        finally { CheckUpdates.IsEnabled = true; }
    }
    private void Download(object sender, RoutedEventArgs e)
    {
        if (_available != null) WindowsUpdates.Download(_available);
    }
    private void Later(object sender, RoutedEventArgs e)
    {
        WindowsUpdates.Later();
        DownloadUpdate.Visibility = LaterUpdate.Visibility = Visibility.Collapsed;
        if (Window.GetWindow(this) is MainWindow owner) owner.UpdateBadge.Visibility = Visibility.Collapsed;
    }
}
