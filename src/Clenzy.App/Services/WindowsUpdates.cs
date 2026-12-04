using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Text.Json;
using Clenzy.Core.Configuration;

namespace Clenzy.App.Services;

internal static class WindowsUpdates
{
    private static readonly HttpClient Client = new() { Timeout = TimeSpan.FromSeconds(15) };
    private static readonly string StatePath = Path.Combine(AppDataLayout.ForCurrentUser().Root, "update-check.json");
    private sealed record State(DateTime LastCheck, DateTime RemindAfter, string? Version);
    private static readonly SemaphoreSlim Gate = new(1);
    private static State Read()
    {
        try { return JsonSerializer.Deserialize<State>(File.ReadAllText(StatePath)) ?? new(default, default, null); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { return new(default, default, null); }
    }

    private static void Save(State state)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(StatePath)!);
        File.WriteAllText(StatePath + ".tmp", JsonSerializer.Serialize(state));
        File.Move(StatePath + ".tmp", StatePath, true);
    }

    public static async Task<Version?> Check(bool manual)
    {
        await Gate.WaitAsync();
        try
        {
            var state = Read();
            var now = DateTime.UtcNow;
            if (manual || now - state.LastCheck >= TimeSpan.FromDays(1))
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, "https://api.github.com/repos/skyemain/Clenzy/releases?per_page=100");
                request.Headers.UserAgent.ParseAdd("Clenzy-Windows/1");
                using var response = await Client.SendAsync(request);
                response.EnsureSuccessStatusCode();
                using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
                Version? newest = null;
                foreach (var release in document.RootElement.EnumerateArray())
                {
                    var tag = release.GetProperty("tag_name").GetString();
                    if (release.GetProperty("draft").GetBoolean() || tag == null || !tag.StartsWith("windows-v", StringComparison.Ordinal) ||
                        !Version.TryParse(tag[9..], out var version) || tag != $"windows-v{version}" ||
                        !release.GetProperty("assets").EnumerateArray().Any(a => a.GetProperty("name").GetString() == FileName(version))) continue;
                    if (newest == null || version > newest) newest = version;
                }
                state = state with { LastCheck = now, Version = newest?.ToString() }; Save(state);
            }
            if (!manual && now < state.RemindAfter) return null;
            var installed = typeof(WindowsUpdates).Assembly.GetName().Version!;
            return Version.TryParse(state.Version, out var latest) && latest > new Version(installed.Major, installed.Minor, installed.Build) ? latest : null;
        }
        finally { Gate.Release(); }
    }

    public static void Later() => Save(Read() with { RemindAfter = DateTime.UtcNow.AddDays(7) });
    private static string FileName(Version version) => $"Clenzy-{version}-win-x64.exe";
    public static void Download(Version version) =>
        Process.Start(new ProcessStartInfo($"https://github.com/skyemain/Clenzy/releases/download/windows-v{version}/{FileName(version)}") { UseShellExecute = true })?.Dispose();
}
