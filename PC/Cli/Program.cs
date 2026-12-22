using System;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Threading;

namespace ProPcRemote.Cli
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            Console.OutputEncoding = Encoding.UTF8;
            string cmd = args.Length > 0 ? args[0].ToLowerInvariant() : "help";

            switch (cmd)
            {
                case "serve":
                    return RunServe(
                        safeMode: args.Contains("--safe-mode"),
                        userFilesOnly: args.Contains("--user-files-only"),
                        autoApprovePin: args.Contains("--auto-approve-pin"));
                case "qr":
                    return RunQr(args.Contains("--json"));
                case "pin":
                    return RunPin();
                case "status":
                    return RunStatus();
                case "devices":
                    return RunDevices();
                case "revoke":
                    return RunRevoke(args.Skip(1).FirstOrDefault());
                case "sysinfo":
                    Console.WriteLine(SystemInfoProvider.GetInfoJson());
                    return 0;
                case "help":
                case "--help":
                case "-h":
                default:
                    PrintHelp();
                    return cmd is "help" or "--help" or "-h" ? 0 : 1;
            }
        }

        private static int RunServe(bool safeMode, bool userFilesOnly, bool autoApprovePin = false)
        {
            var policy = new ProPcRemote.Backend.InMemoryRemotePolicyStore(
                new ProPcRemote.Backend.RemotePolicySnapshot(
                    SafeModeEnabled: safeMode,
                    RestrictFilesToUserProfile: userFilesOnly));

            var server = new NetworkServer(policyStore: policy)
            {
                RequirePinApproval = !autoApprovePin
            };
            server.OnPairApprovalRequested = req => PromptCliApprovalAsync(req);
            using var exitEvent = new ManualResetEventSlim(false);

            Console.CancelKeyPress += (_, e) =>
            {
                e.Cancel = true;
                exitEvent.Set();
            };

            server.OnLogMessage += msg => Console.WriteLine($"[{DateTime.Now:HH:mm:ss}] {msg}");
            server.OnClientConnected += id => Console.WriteLine($"[{DateTime.Now:HH:mm:ss}] CONNECTED: {id}");
            server.OnClientDisconnected += id => Console.WriteLine($"[{DateTime.Now:HH:mm:ss}] DISCONNECTED: {id}");
            server.OnCommandReceived += (action, key) => Console.WriteLine($"[{DateTime.Now:HH:mm:ss}] CMD: {action} ({key})");

            server.Start();
            PrintPairingBanner(server, safeMode, userFilesOnly);

            Console.WriteLine("Press Ctrl+C to stop the server...");
            exitEvent.Wait();
            server.Stop();
            return 0;
        }

        private static int RunQr(bool rawJson)
        {
            var server = new NetworkServer();
            string payload = server.GetQrPayload();
            if (rawJson)
            {
                Console.WriteLine(payload);
            }
            else
            {
                Console.WriteLine($"PIN: {server.CurrentPin} (expires in {server.SecondsUntilPinExpiry}s)");
                Console.WriteLine(QrMatrixGenerator.RenderTerminal(payload));
                Console.WriteLine($"Payload: {payload}");
            }
            return 0;
        }

        private static int RunPin()
        {
            var pairing = new PairingService();
            Console.WriteLine($"PIN: {pairing.CurrentPin} (valid for {pairing.SecondsUntilPinExpiry}s)");
            return 0;
        }

        private static int RunStatus()
        {
            var pairing = new PairingService();
            var ips = NetworkInterface.GetAllNetworkInterfaces()
                .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                            n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
                .SelectMany(n => n.GetIPProperties().UnicastAddresses
                    .Where(a => a.Address.AddressFamily == AddressFamily.InterNetwork)
                    .Select(a => $"{n.Name}: {a.Address}"))
                .ToList();

            Console.WriteLine($"Host:          {Dns.GetHostName()}");
            Console.WriteLine($"TCP Port:      45556 (UDP Discovery: 45555)");
            Console.WriteLine($"Session PIN:   {pairing.CurrentPin} (expires in {pairing.SecondsUntilPinExpiry}s)");
            Console.WriteLine("Active IPv4s:");
            foreach (var ip in ips)
                Console.WriteLine($"  - {ip}");

            Console.WriteLine($"Paired Devices: {pairing.PairedDevices.Count}/{PairingService.MaxPairedDevices}");
            foreach (var dev in pairing.PairedDevices)
                Console.WriteLine($"  * {dev.DeviceName} ({dev.DeviceId}) — Paired {dev.PairedAtUtc:yyyy-MM-dd HH:mm} UTC");
            return 0;
        }

        private static int RunDevices()
        {
            var pairing = new PairingService();
            if (pairing.PairedDevices.Count == 0)
            {
                Console.WriteLine("No paired devices.");
                return 0;
            }
            foreach (var dev in pairing.PairedDevices)
                Console.WriteLine($"{dev.DeviceId}  |  {dev.DeviceName}  |  Paired {dev.PairedAtUtc:yyyy-MM-dd HH:mm} UTC");
            return 0;
        }

        private static int RunRevoke(string? target)
        {
            var pairing = new PairingService();
            if (pairing.PairedDevices.Count == 0)
            {
                Console.WriteLine("No paired devices found.");
                return 0;
            }
            if (string.IsNullOrWhiteSpace(target) || target == "--all")
            {
                int count = pairing.PairedDevices.Count;
                pairing.RevokePairedDevice();
                Console.WriteLine($"Revoked all {count} paired device(s).");
                return 0;
            }
            if (pairing.RevokeDevice(target))
            {
                Console.WriteLine($"Revoked device: {target}");
                return 0;
            }
            Console.WriteLine($"Device not found: {target}");
            return 1;
        }

        private static void PrintPairingBanner(NetworkServer server, bool safeMode, bool userFilesOnly)
        {
            string payload = server.GetQrPayload();
            Console.WriteLine("==========================================");
            Console.WriteLine("  ProPcRemote Headless Server (Protocol v2)");
            Console.WriteLine($"  Pairing PIN: {server.CurrentPin}");
            Console.WriteLine($"  Safe Mode: {(safeMode ? "ON" : "OFF")} · UserFilesOnly: {(userFilesOnly ? "ON" : "OFF")}");
            Console.WriteLine($"  Paired Devices: {server.PairedDevices.Count}/{PairingService.MaxPairedDevices}");
            Console.WriteLine("==========================================");
            Console.WriteLine(QrMatrixGenerator.RenderTerminal(payload));
        }

        private static async System.Threading.Tasks.Task<bool> PromptCliApprovalAsync(PendingPairRequest req)
        {
            Console.WriteLine();
            Console.WriteLine("==========================================");
            Console.WriteLine($"  PIN PAIRING REQUEST: {req.DeviceName} ({req.RemoteIp})");
            if (!string.IsNullOrEmpty(req.SasCode))
                Console.WriteLine($"  Verification Code (SAS): {req.SasCode}");
            Console.Write("  Approve pairing? [y/N] (auto-denies in 45s): ");

            var readTask = System.Threading.Tasks.Task.Run(() => Console.ReadLine());
            var completed = await System.Threading.Tasks.Task.WhenAny(
                readTask,
                System.Threading.Tasks.Task.Delay(TimeSpan.FromSeconds(45)));
            if (completed != readTask)
            {
                Console.WriteLine("timed out (denied).");
                return false;
            }
            string? answer = await readTask;
            return string.Equals(answer?.Trim(), "y", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(answer?.Trim(), "yes", StringComparison.OrdinalIgnoreCase);
        }

        private static void PrintHelp()
        {
            Console.WriteLine("ProPcRemote CLI (propcremote-cli)");
            Console.WriteLine();
            Console.WriteLine("Usage:");
            Console.WriteLine("  propcremote-cli serve [--safe-mode] [--user-files-only] [--auto-approve-pin]");
            Console.WriteLine("  propcremote-cli qr [--json]");
            Console.WriteLine("  propcremote-cli pin");
            Console.WriteLine("  propcremote-cli status");
            Console.WriteLine("  propcremote-cli devices");
            Console.WriteLine("  propcremote-cli revoke [deviceId|--all]");
            Console.WriteLine("  propcremote-cli sysinfo");
        }
    }
}
