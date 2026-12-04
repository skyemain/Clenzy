using System.Runtime.InteropServices;

namespace Clenzy.Windows;

public static class RecoverableFiles
{
    [ComImport, Guid("947AAB5F-0A5C-4C13-B4D6-4BF7836FC9F8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFileOperation
    {
        // The unused slots preserve the native IFileOperation vtable order.
        void Advise(); void Unadvise(); void SetOperationFlags(uint flags);
        void SetProgressMessage(); void SetProgressDialog(); void SetProperties(); void SetOwnerWindow();
        void ApplyPropertiesToItem(); void ApplyPropertiesToItems(); void RenameItem(); void RenameItems();
        void MoveItem(); void MoveItems(); void CopyItem(); void CopyItems();
        void DeleteItem(IntPtr item, IntPtr sink);
        void DeleteItems(); void NewItem(); void PerformOperations();
        void GetAnyOperationsAborted([MarshalAs(UnmanagedType.Bool)] out bool aborted);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(string path, IntPtr context, ref Guid iid,
        out IntPtr item);

    public static void Recycle(string path)
    {
        var itemType = new Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE");
        IntPtr item = IntPtr.Zero;
        IFileOperation? operation = null;
        try
        {
            SHCreateItemFromParsingName(path, IntPtr.Zero, ref itemType, out item);
            var type = Type.GetTypeFromCLSID(new Guid("3AD05575-8857-4850-9277-11B85BDB8E09"), true)!;
            operation = (IFileOperation)Activator.CreateInstance(type)!;
            // Recycle, record Undo, stop on errors, and operate on this item only.
            operation.SetOperationFlags(0x00080000 | 0x20000000 | 0x00100000 | 0x0400 | 0x2000 | 0x0004 | 0x0010);
            operation.DeleteItem(item, IntPtr.Zero);
            operation.PerformOperations();
            operation.GetAnyOperationsAborted(out var aborted);
            if (aborted || File.Exists(path)) throw new IOException("Windows could not recycle this file.");
        }
        catch (COMException e) { throw new IOException("Windows could not recycle this file.", e); }
        finally
        {
            if (item != IntPtr.Zero) Marshal.Release(item);
            if (operation != null) Marshal.FinalReleaseComObject(operation);
        }
    }
}
