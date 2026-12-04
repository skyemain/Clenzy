using System.Runtime.InteropServices;

namespace Clenzy.App.Views;

internal static class GpuUsage
{
    public static double? Read()
    {
        var type = Type.GetTypeFromProgID("WbemScripting.SWbemLocator");
        if (type is null) return null;
        object? locator = null, service = null, rows = null;
        try
        {
            locator = Activator.CreateInstance(type);
            service = ((dynamic)locator!).ConnectServer(".", @"root\cimv2");
            rows = ((dynamic)service!).ExecQuery("SELECT Name, UtilizationPercentage FROM Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine");
            var engines = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
            foreach (object row in (dynamic)rows!)
            {
                try
                {
                    string name = Convert.ToString(((dynamic)row).Name) ?? "";
                    int separator = name.IndexOf("_luid_", StringComparison.OrdinalIgnoreCase);
                    if (separator < 0) continue;
                    string engine = name[(separator + 1)..];
                    engines[engine] = engines.GetValueOrDefault(engine) + Convert.ToDouble(((dynamic)row).UtilizationPercentage);
                }
                finally { Release(row); }
            }
            return engines.Count == 0 ? null : Math.Clamp(engines.Values.Max(), 0, 100);
        }
        catch (Exception error) when (error is COMException or UnauthorizedAccessException or InvalidOperationException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException)
        { return null; }
        finally { Release(rows); Release(service); Release(locator); }
    }

    private static void Release(object? value)
    {
        if (value != null && Marshal.IsComObject(value)) Marshal.ReleaseComObject(value);
    }
}
