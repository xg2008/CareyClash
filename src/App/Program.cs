using System;
using System.Threading;
using System.Windows;

namespace CareyClash.App
{
    static class Program
    {
        private static Mutex _singleInstanceMutex;

        [STAThread]
        static void Main(string[] args)
        {
            bool createdNew;
            _singleInstanceMutex = new Mutex(true, "CareyClash_SingleInstance_Mutex_V2", out createdNew);
            if (!createdNew)
            {
                var tmpApp = new Application();
                ModalTheme.ShowAppleAlert("CareyClash", "CareyClash 已在后台托盘运行，请点击任务栏右下角图标打开。", false, false);
                return;
            }

            bool silent = false;
            if (args != null)
            {
                foreach (string a in args)
                {
                    if (string.Equals(a, "--silent", StringComparison.OrdinalIgnoreCase))
                    {
                        silent = true;
                        break;
                    }
                }
            }

            var app = new Application();
            app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            var win = new MainWindow(silent);
            if (!silent)
            {
                win.Show();
            }
            app.Run();
        }
    }
}
