using System.Diagnostics;
using System.Runtime.InteropServices;
using Forms = System.Windows.Forms;

namespace Clenzy.App.Views;

internal sealed class PcUpdates : Forms.Form
{
    private readonly Forms.ListBox _list = new() { Dock = Forms.DockStyle.Fill };
    private readonly Forms.Label _status = new() { Dock = Forms.DockStyle.Top, Height = 30 };
    private readonly Forms.Button _refresh = new() { Text = "Check again", AutoSize = true };

    public PcUpdates()
    {
        Text = "Windows updates and security"; Width = 780; Height = 420;
        var bar = new Forms.FlowLayoutPanel { Dock = Forms.DockStyle.Bottom, AutoSize = true };
        bar.Controls.Add(_refresh);
        foreach (var (label, uri) in new[] { ("Windows Update", "ms-settings:windowsupdate"), ("Windows Security", "windowsdefender:"), ("Startup apps", "ms-settings:startupapps") })
        {
            var button = new Forms.Button { Text = label, AutoSize = true };
            button.Click += (_, _) => Process.Start(new ProcessStartInfo(uri) { UseShellExecute = true })?.Dispose();
            bar.Controls.Add(button);
        }
        _refresh.Click += (_, _) => Scan();
        Shown += (_, _) => Scan();
        Controls.Add(_list); Controls.Add(_status); Controls.Add(bar);
    }

    private async void Scan()
    {
        _refresh.Enabled = false;
        _list.Items.Clear();
        _status.Text = "Checking Windows Update…";
        try
        {
            var titles = await Task.Run(ReadUpdates);
            if (IsDisposed) return;
            _list.Items.AddRange(titles);
            _status.Text = $"{titles.Length} available · Checked {DateTime.Now:t}";
        }
        catch (Exception ex) when (ex is COMException or UnauthorizedAccessException or InvalidOperationException)
        { if (!IsDisposed) _status.Text = "Windows Update is unavailable. Open Windows Update for details."; }
        finally { if (!IsDisposed) _refresh.Enabled = true; }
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
