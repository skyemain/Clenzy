using System.Runtime.InteropServices;

namespace Clenzy.App.Views;

internal static class GpuUsage
{
    [StructLayout(LayoutKind.Sequential)]
    private struct CounterItem
    {
        public IntPtr Name;
        public uint Status;
        public double Value;
    }

    [DllImport("pdh.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern uint PdhOpenQueryW(string? source, nuint userData, out IntPtr query);
    [DllImport("pdh.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern uint PdhAddEnglishCounterW(IntPtr query, string path, nuint userData, out IntPtr counter);
    [DllImport("pdh.dll")]
    private static extern uint PdhCollectQueryData(IntPtr query);
    [DllImport("pdh.dll")]
    private static extern uint PdhCloseQuery(IntPtr query);
    [DllImport("pdh.dll", ExactSpelling = true)]
    private static extern uint PdhGetFormattedCounterArrayW(IntPtr counter, uint format, ref uint bytes, out uint count, IntPtr buffer);

    public static double? Read() => ReadCounters() ?? ReadWmi();

    private static double? ReadCounters()
    {
        if (PdhOpenQueryW(null, 0, out var query) != 0) return null;
        try
        {
            if (PdhAddEnglishCounterW(query, @"\GPU Engine(*)\Utilization Percentage", 0, out var counter) != 0 ||
                PdhCollectQueryData(query) != 0) return null;
            Thread.Sleep(500);
            if (PdhCollectQueryData(query) != 0) return null;

            const uint formatDouble = 0x200;
            const uint moreData = 0x800007D2;
            uint bytes = 0;
            for (int attempt = 0; attempt < 3; attempt++)
            {
                if (PdhGetFormattedCounterArrayW(counter, formatDouble, ref bytes, out _, IntPtr.Zero) != moreData ||
                    bytes == 0 || bytes > 32 * 1024 * 1024) return null;
                var buffer = Marshal.AllocHGlobal((int)bytes);
                try
                {
                    uint status = PdhGetFormattedCounterArrayW(counter, formatDouble, ref bytes, out uint count, buffer);
                    if (status == moreData) continue;
                    if (status != 0) return null;
                    var engines = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
                    int stride = Marshal.SizeOf<CounterItem>();
                    for (int index = 0; index < count; index++)
                    {
                        var item = Marshal.PtrToStructure<CounterItem>(IntPtr.Add(buffer, index * stride));
                        if (item.Status <= 1) AddEngine(engines, Marshal.PtrToStringUni(item.Name), item.Value);
                    }
                    return Busiest(engines);
                }
                finally { Marshal.FreeHGlobal(buffer); }
            }
            return null;
        }
        finally { PdhCloseQuery(query); }
    }

    private static void AddEngine(Dictionary<string, double> engines, string? instance, double percent)
    {
        int adapterStart = instance?.IndexOf("_luid_", StringComparison.OrdinalIgnoreCase) ?? -1;
        if (adapterStart < 0 || !double.IsFinite(percent)) return;
        // The suffix identifies the adapter and engine. Sum processes only within that engine.
        string engine = instance![(adapterStart + 1)..];
        engines[engine] = engines.GetValueOrDefault(engine) + Math.Max(0, percent);
    }

    private static double? Busiest(Dictionary<string, double> engines) =>
        engines.Count == 0 ? null : Math.Clamp(engines.Values.Max(), 0, 100);

    private static double? ReadWmi()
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
                    AddEngine(engines, Convert.ToString(((dynamic)row).Name), Convert.ToDouble(((dynamic)row).UtilizationPercentage));
                }
                finally { Release(row); }
            }
            return Busiest(engines);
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
