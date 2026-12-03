using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

namespace TopTrainingLauncher
{
    internal static class Program
    {
        [STAThread]
        private static void Main()
        {
            try
            {
                string baseDir = AppDomain.CurrentDomain.BaseDirectory;
                string rootDir = baseDir;

                if (!Directory.Exists(Path.Combine(rootDir, ".venv")) &&
                    Directory.Exists(Path.GetFullPath(Path.Combine(baseDir, "..", ".venv"))))
                {
                    rootDir = Path.GetFullPath(Path.Combine(baseDir, ".."));
                }

                string pythonExe = Path.Combine(rootDir, ".venv", "Scripts", "python.exe");
                string appScript = Path.Combine(rootDir, "app_pc", "app_main.py");

                if (!File.Exists(pythonExe))
                {
                    MessageBox.Show(
                        "Ambiente virtual (.venv) nao encontrado em:\n" + pythonExe +
                        "\n\nCertifique-se de que a pasta .venv existe na raiz do projeto.",
                        "Top Training - Erro ao Iniciar",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Error
                    );
                    return;
                }

                if (!File.Exists(appScript))
                {
                    MessageBox.Show(
                        "Script principal nao encontrado em:\n" + appScript,
                        "Top Training - Erro ao Iniciar",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Error
                    );
                    return;
                }

                var psi = new ProcessStartInfo
                {
                    FileName = pythonExe,
                    Arguments = "\"" + appScript + "\"",
                    WorkingDirectory = rootDir,
                    UseShellExecute = true
                };

                Process.Start(psi);
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "Ocorreu um erro ao iniciar o Top Training:\n" + ex.Message,
                    "Top Training - Erro",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
            }
        }
    }
}
