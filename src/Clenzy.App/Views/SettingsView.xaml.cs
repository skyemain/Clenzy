using System.Windows.Controls;
using System.Windows;
using Clenzy.App.Services;

namespace Clenzy.App.Views;

public partial class SettingsView : UserControl
{
    public SettingsView()
    {
        InitializeComponent();
        VitalsHost.Content = new PcVitals();
        Loaded += async (_, _) => await Refresh(false);
    }
    private void DebloatClick(object sender, RoutedEventArgs e)
    {
        if (Window.GetWindow(this) is MainWindow window) window.OpenDebloat();
    }

    private Version? _available;
    private async void CheckUpdate(object sender, RoutedEventArgs e) => await Refresh(true);
    private async Task Refresh(bool manual)
    {
        CheckUpdates.IsEnabled = false;
        try
        {
            _available = manual ? await WindowsUpdates.Check(true) : WindowsUpdates.Confirmed;
            DownloadUpdate.Visibility = _available == null ? Visibility.Collapsed : Visibility.Visible;
            DownloadUpdate.Content = $"Download {_available}";
            UpdateStatus.Text = manual && _available == null ? "Up to date" : "";
        }
        catch (Exception e) when (e is System.Net.Http.HttpRequestException or OperationCanceledException or System.IO.IOException or UnauthorizedAccessException or System.Text.Json.JsonException)
        { UpdateStatus.Text = "Could not check for updates."; }
        finally { CheckUpdates.IsEnabled = true; }
    }
    private async void Download(object sender, RoutedEventArgs e)
    {
        if (_available == null) return;
        DownloadUpdate.IsEnabled = false;
        UpdateStatus.Text = "Downloading and verifying…";
        try { await WindowsUpdates.Install(_available); UpdateStatus.Text = "Setup opened."; }
        catch (Exception ex) when (ex is System.IO.IOException or UnauthorizedAccessException or System.Net.Http.HttpRequestException or OperationCanceledException or System.ComponentModel.Win32Exception or System.Text.Json.JsonException)
        { UpdateStatus.Text = "Update could not start. " + ex.Message; }
        finally { DownloadUpdate.IsEnabled = true; }
    }
}
