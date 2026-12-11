// Experiment only (not part of win-macnifier): a WinUI 3 window that logs the keyboard input it receives,
// to see how Alt-based shortcuts behave in apps built like the Windows 11 Notepad (WinUI 3 menu bar with
// access keys, text in a Win32 RichEdit window).
// Arguments: <log file> [xaml|richedit]   (richedit: focus a RichEdit child window instead of a XAML TextBox)
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace XamlProbe
{
    public static class Program
    {
        [STAThread]
        static int Main(string[] args)
        {
            string log = args.Length > 0 ? args[0] : Path.Combine(Path.GetTempPath(), "xamlprobe.log");
            AppDomain.CurrentDomain.UnhandledException += (s, e) => File.AppendAllText(log, "crash " + e.ExceptionObject + Environment.NewLine);
            try
            {
                File.AppendAllText(log, "start" + Environment.NewLine);
                WinRT.ComWrappersSupport.InitializeComWrappers();
                Application.Start(p =>
                {
                    var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
                    SynchronizationContext.SetSynchronizationContext(context);
                    _ = new ProbeApp(args);
                });
                return 0;
            }
            catch (Exception ex)
            {
                File.AppendAllText(log, "failed " + ex + Environment.NewLine);
                return 3;
            }
        }
    }

    public sealed class ProbeApp : Application
    {
        const string Sample = "alpha beta gamma delta";
        static ProbeApp instance;
        static Native.HookProc getMessageHook, callWindowHook;   // kept alive while the hooks exist

        readonly string logPath;
        readonly bool richEditMode;
        readonly long started = Environment.TickCount64;
        Window window;
        TextBox box;
        IntPtr mainHwnd, edit;
        int lastStart = -1, lastEnd = -1;
        string lastText;
        DispatcherQueueTimer pollTimer, readyTimer;

        public ProbeApp(string[] args)
        {
            instance = this;
            logPath = args.Length > 0 ? args[0] : Path.Combine(Path.GetTempPath(), "xamlprobe.log");
            richEditMode = args.Length > 1 && args[1] == "richedit";
            UnhandledException += (s, e) => Log("unhandled " + e.Exception);
        }

        void Log(string text)
        {
            try
            {
                File.AppendAllText(logPath, (Environment.TickCount64 - started).ToString().PadLeft(6) + " " + text + Environment.NewLine);
            }
            catch
            {
            }
        }

        protected override void OnLaunched(LaunchActivatedEventArgs e)
        {
            Log("launched");
            try
            {
                Setup();
            }
            catch (Exception ex)
            {
                Log("setup failed " + ex);
            }
        }

        void Setup()
        {
            try
            {
                Resources.MergedDictionaries.Add(new XamlControlsResources());
            }
            catch (Exception ex)
            {
                Log("no XamlControlsResources: " + ex.Message);
            }

            window = new Window { Title = "XamlProbe" };
            var root = new StackPanel { Spacing = 8, Padding = new Thickness(8) };
            var menu = new MenuBar();
            foreach (var (title, key) in new[] { ("File", "F"), ("Edit", "E"), ("View", "V") })
            {
                var item = new MenuBarItem { Title = title, AccessKey = key };
                item.Items.Add(new MenuFlyoutItem { Text = title + " item" });
                menu.Items.Add(item);
            }
            root.Children.Add(menu);
            root.Children.Add(new Button { Content = "Help", AccessKey = "H" });
            box = new TextBox { Text = Sample };
            root.Children.Add(box);
            window.Content = root;

            root.AddHandler(UIElement.KeyDownEvent, new KeyEventHandler((s, a) => Log("xaml down " + (int)a.Key + " " + a.Key + (a.Handled ? " handled" : ""))), true);
            root.AddHandler(UIElement.KeyUpEvent, new KeyEventHandler((s, a) => Log("xaml up " + (int)a.Key + " " + a.Key + (a.Handled ? " handled" : ""))), true);
            AccessKeyManager.IsDisplayModeEnabledChanged += (s, a) => Log("akmode " + AccessKeyManager.IsDisplayModeEnabled);
            box.SelectionChanged += (s, a) => { if (!richEditMode) Log("caret " + box.SelectionStart + " len " + box.SelectionLength); };
            box.TextChanged += (s, a) => { if (!richEditMode) Log("text " + box.Text); };
            window.Activated += (s, a) => Log("activated " + a.WindowActivationState);

            window.Activate();
            mainHwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
            uint thread = Native.GetCurrentThreadId();
            getMessageHook = GetMessageHook;
            callWindowHook = CallWindowHook;
            Native.SetWindowsHookEx(Native.WH_GETMESSAGE, getMessageHook, IntPtr.Zero, thread);
            Native.SetWindowsHookEx(Native.WH_CALLWNDPROC, callWindowHook, IntPtr.Zero, thread);

            if (richEditMode)
            {
                Native.LoadLibrary("msftedit.dll");
                edit = Native.CreateWindowEx(0, "RICHEDIT50W", Sample,
                    Native.WS_CHILD | Native.WS_VISIBLE | Native.WS_BORDER | Native.ES_MULTILINE,
                    10, 170, 500, 120, mainHwnd, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
                Native.SetWindowPos(edit, IntPtr.Zero, 10, 170, 500, 120, 0x0040);
                Log("richedit window " + edit);
            }

            var queue = DispatcherQueue.GetForCurrentThread();
            pollTimer = queue.CreateTimer();
            pollTimer.Interval = TimeSpan.FromMilliseconds(20);
            pollTimer.Tick += (s, a) => PollRichEdit();
            pollTimer.Start();

            // Focus the text and put the caret at the end, then tell the test driver it can send keys.
            readyTimer = queue.CreateTimer();
            readyTimer.Interval = TimeSpan.FromMilliseconds(1000);
            readyTimer.IsRepeating = false;
            readyTimer.Tick += (s, a) =>
            {
                if (richEditMode)
                {
                    Native.SetFocus(edit);
                    Native.SendMessage(edit, Native.EM_SETSEL, (IntPtr)Sample.Length, (IntPtr)Sample.Length);
                }
                else
                {
                    box.Focus(FocusState.Keyboard);
                    box.Select(Sample.Length, 0);
                }
                Log("ready focus=" + Who(Native.GetFocus()) + " foreground=" + Who(Native.GetForegroundWindow()));
            };
            readyTimer.Start();
        }

        void PollRichEdit()
        {
            if (!richEditMode || edit == IntPtr.Zero)
                return;
            Native.SendMessage(edit, Native.EM_GETSEL, out int selStart, out int selEnd);
            if (selStart != lastStart || selEnd != lastEnd)
            {
                lastStart = selStart;
                lastEnd = selEnd;
                Log("caret " + selStart + " len " + (selEnd - selStart));
            }
            var text = new StringBuilder(Native.GetWindowTextLength(edit) + 1);
            Native.GetWindowText(edit, text, text.Capacity);
            string now = text.ToString();
            if (now != lastText)
            {
                if (lastText != null)
                    Log("text " + now);
                lastText = now;
            }
        }

        string Who(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero)
                return "none";
            if (hwnd == mainHwnd)
                return "main";
            if (hwnd == edit)
                return "richedit";
            var name = new StringBuilder(256);
            Native.GetClassName(hwnd, name, name.Capacity);
            return name.ToString();
        }

        static string MessageName(uint message)
        {
            switch (message)
            {
                case 0x100: return "KEYDOWN";
                case 0x101: return "KEYUP";
                case 0x102: return "CHAR";
                case 0x104: return "SYSKEYDOWN";
                case 0x105: return "SYSKEYUP";
                case 0x106: return "SYSCHAR";
                default: return "0x" + message.ToString("X");
            }
        }

        static IntPtr GetMessageHook(int code, IntPtr wParam, IntPtr lParam)
        {
            if (code >= 0 && wParam.ToInt64() == 1)
            {
                var msg = Marshal.PtrToStructure<Native.MSG>(lParam);
                if (msg.message >= 0x100 && msg.message <= 0x109)
                    instance.Log("msg " + MessageName(msg.message) + " vk=0x" + msg.wParam.ToInt64().ToString("X2") + " to=" + instance.Who(msg.hwnd));
            }
            return Native.CallNextHookEx(IntPtr.Zero, code, wParam, lParam);
        }

        static IntPtr CallWindowHook(int code, IntPtr wParam, IntPtr lParam)
        {
            if (code >= 0)
            {
                var cwp = Marshal.PtrToStructure<Native.CWPSTRUCT>(lParam);
                if (cwp.message == 0x0112)
                    instance.Log("syscommand 0x" + (cwp.wParam.ToInt64() & 0xFFF0).ToString("X4") + " to=" + instance.Who(cwp.hwnd));
                else if (cwp.message == 0x0211)
                    instance.Log("entermenuloop to=" + instance.Who(cwp.hwnd));
            }
            return Native.CallNextHookEx(IntPtr.Zero, code, wParam, lParam);
        }
    }

    static class Native
    {
        public const int WH_GETMESSAGE = 3, WH_CALLWNDPROC = 4;
        public const uint WS_CHILD = 0x40000000, WS_VISIBLE = 0x10000000, WS_BORDER = 0x00800000, ES_MULTILINE = 0x0004;
        public const uint EM_GETSEL = 0x00B0, EM_SETSEL = 0x00B1;

        public delegate IntPtr HookProc(int code, IntPtr wParam, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        public struct MSG
        {
            public IntPtr hwnd;
            public uint message;
            public IntPtr wParam;
            public IntPtr lParam;
            public uint time;
            public int ptX;
            public int ptY;
            public uint lPrivate;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct CWPSTRUCT
        {
            public IntPtr lParam;
            public IntPtr wParam;
            public uint message;
            public IntPtr hwnd;
        }

        [DllImport("user32.dll", SetLastError = true)]
        public static extern IntPtr SetWindowsHookEx(int idHook, HookProc proc, IntPtr module, uint threadId);

        [DllImport("user32.dll")]
        public static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr wParam, IntPtr lParam);

        [DllImport("kernel32.dll")]
        public static extern uint GetCurrentThreadId();

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        public static extern IntPtr LoadLibrary(string name);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern IntPtr CreateWindowEx(uint exStyle, string className, string windowName, uint style,
            int x, int y, int width, int height, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);

        [DllImport("user32.dll")]
        public static extern IntPtr SetFocus(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern IntPtr GetFocus();

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int width, int height, uint flags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern IntPtr SendMessage(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern IntPtr SendMessage(IntPtr hwnd, uint message, out int wParam, out int lParam);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowTextLength(IntPtr hwnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
    }
}
