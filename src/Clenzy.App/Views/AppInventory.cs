using System.IO;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace Clenzy.App.Views;

internal static class AppInventory
{
    internal static void Show(Forms.Form? owner, Action<string> inspect)
    {
        using var dialog = new Forms.Form { Text = "Installed apps and storage", Width = 920, Height = 570 };
        var apps = new Forms.ListView { Dock = Forms.DockStyle.Fill, View = Forms.View.Details, FullRowSelect = true };
        apps.Columns.Add("App", 210); apps.Columns.Add("Version", 95); apps.Columns.Add("Publisher", 155); apps.Columns.Add("Install folder", 410);
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var hive in new[] { RegistryHive.CurrentUser, RegistryHive.LocalMachine })
        foreach (var view in new[] { RegistryView.Registry64, RegistryView.Registry32 })
        {
            using var registry = RegistryKey.OpenBaseKey(hive, view);
            using var uninstall = registry.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall");
            if (uninstall == null) continue;
            foreach (var id in uninstall.GetSubKeyNames())
            {
                try
                {
                    using var app = uninstall.OpenSubKey(id);
                    if (app?.GetValue("DisplayName") is not string name || app.GetValue("SystemComponent") is 1) continue;
                    var location = (app.GetValue("InstallLocation") as string)?.Trim('"') ?? "";
                    var version = app.GetValue("DisplayVersion") as string ?? "";
                    if (!seen.Add(name + "|" + version + "|" + location)) continue;
                    apps.Items.Add(new Forms.ListViewItem([name, version, app.GetValue("Publisher") as string ?? "", location]));
                }
                catch (Exception e) when (e is UnauthorizedAccessException or System.Security.SecurityException or IOException) { }
            }
        }
        apps.Sorting = Forms.SortOrder.Ascending;
        var bar = new Forms.FlowLayoutPanel { Dock = Forms.DockStyle.Bottom, AutoSize = true };
        void Add(string title, Action action)
        {
            var button = new Forms.Button { Text = title, AutoSize = true }; button.Click += (_, _) => action(); bar.Controls.Add(button);
        }
        void Folder(string? path)
        {
            if (!Path.IsPathFullyQualified(path ?? "") || !Directory.Exists(path)) { Forms.MessageBox.Show(dialog, "The app did not report an install folder."); return; }
            dialog.Close(); inspect(path);
        }
        Add("Inspect install folder", () => Folder(apps.SelectedItems.Count == 1 ? apps.SelectedItems[0].SubItems[3].Text : null));
        Add("Inspect local app data", () => Folder(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData)));
        Add("Inspect roaming app data", () => Folder(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData)));
        Add("Uninstall in Settings", () => System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-settings:appsfeatures") { UseShellExecute = true })?.Dispose());
        dialog.Controls.Add(apps); dialog.Controls.Add(bar); dialog.ShowDialog(owner);
    }
}
