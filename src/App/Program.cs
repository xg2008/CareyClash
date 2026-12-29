using System;
using System.Threading;
using System.Windows;

namespace CareyClash.App
{
    static class Program
    {
        [STAThread]
        static void Main(string[] args)
        {
            bool silent = Array.Exists(args, a => string.Equals(a, "--silent", StringComparison.OrdinalIgnoreCase));
            bool first;
            using (var toggle = new EventWaitHandle(false, EventResetMode.AutoReset, "CareyClash_Toggle_V105"))
            using (var mutex = new Mutex(true, "CareyClash_SingleInstance_Mutex_V2", out first))
            {
                if (!first)
                {
                    if (!silent) toggle.Set();
                    return;
                }

                var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                var win = new MainWindow(silent);
                var listener = ThreadPool.RegisterWaitForSingleObject(toggle, delegate
                {
                    if (!app.Dispatcher.HasShutdownStarted) app.Dispatcher.BeginInvoke(new Action(win.TogglePanel));
                }, null, Timeout.Infinite, false);
                try
                {
                    if (!silent) win.Show();
                    app.Run();
                }
                finally { listener.Unregister(null); }
            }
        }
    }
}
