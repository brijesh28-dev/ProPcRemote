using System;
using System.IO;
using System.Text.Json;

namespace ProPcRemote.Tests
{
    public class PairingServiceTests : IDisposable
    {
        private readonly string _tempDir;
        private DateTime _now = new(2026, 12, 11, 10, 0, 0, DateTimeKind.Utc);

        public PairingServiceTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "ProPcRemote_Tests_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
        }

        public void Dispose()
        {
            try { Directory.Delete(_tempDir, recursive: true); } catch { }
        }

        [Fact]
        public void PinExpiresAfterLifetime_AndEnsureValidPinRotatesIt()
        {
            var svc = new PairingService(_tempDir, () => _now);
            string initialPin = svc.CurrentPin;
            string initialQr = svc.CurrentQrSecret;

            Assert.Equal(6, initialPin.Length);
            Assert.False(string.IsNullOrWhiteSpace(initialQr));
            Assert.True(svc.ValidatePin(initialPin));
            Assert.False(svc.IsPinExpired);

            _now = _now.Add(PairingService.DefaultPinLifetime).AddSeconds(1);

            Assert.True(svc.IsPinExpired);
            Assert.False(svc.ValidatePin(initialPin));
            Assert.True(svc.EnsureValidPin());
            Assert.False(svc.IsPinExpired);
            Assert.NotEqual(initialQr, svc.CurrentQrSecret);
        }

        [Fact]
        public void MultiDeviceAllowlist_CapsAtMaxDevices_AndRevokesIndividually()
        {
            var svc = new PairingService(_tempDir, () => _now);
            for (int i = 1; i <= PairingService.MaxPairedDevices + 2; i++)
            {
                _now = _now.AddMinutes(1);
                string pub = Convert.ToBase64String(new byte[32] { (byte)i, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 });
                svc.PairDevice($"dev_{i}", $"Phone {i}", pub);
            }

            Assert.Equal(PairingService.MaxPairedDevices, svc.PairedDevices.Count);
            // Reload from disk DPAPI store
            var reloaded = new PairingService(_tempDir, () => _now);
            Assert.Equal(PairingService.MaxPairedDevices, reloaded.PairedDevices.Count);

            var target = reloaded.PairedDevices[0];
            Assert.True(reloaded.RevokeDevice(target.DeviceId));
            Assert.Equal(PairingService.MaxPairedDevices - 1, reloaded.PairedDevices.Count);
            Assert.Null(reloaded.GetAuthorizedPairToken(target.DeviceId, target.PublicKeyBase64));
        }

        [Fact]
        public void BuildQrPayload_IncludesVersion2AndQrSecret()
        {
            var svc = new PairingService(_tempDir, () => _now);
            string json = svc.BuildQrPayload(new[] { "192.168.1.50" }, 45556);
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;

            Assert.Equal(2, root.GetProperty("v").GetInt32());
            Assert.Equal("192.168.1.50", root.GetProperty("host").GetString());
            Assert.Equal(45556, root.GetProperty("port").GetInt32());
            Assert.Equal(svc.CurrentPin, root.GetProperty("pin").GetString());
            Assert.Equal(svc.CurrentQrSecret, root.GetProperty("qrSecret").GetString());
            Assert.Equal(svc.PcIdentityPublicKeyBase64, root.GetProperty("pub").GetString());
        }

        [Fact]
        public void BuildAuthTranscript_BindsEphemeralKeys()
        {
            string t1 = PairingService.BuildAuthTranscript("d1", "mId", "pId", "pEph1", "mEph", "sn", "cn");
            string t2 = PairingService.BuildAuthTranscript("d1", "mId", "pId", "pEph2", "mEph", "sn", "cn");
            Assert.NotEqual(t1, t2);
            Assert.Contains("pEph1", t1);
            Assert.Contains("mEph", t1);
        }

        [Fact]
        public void SanitizeDeviceName_StripsControlCharsAndColons()
        {
            Assert.Equal("Pixel_9_Pro", PairingService.SanitizeDeviceName("Pixel:9\r\n_Pro"));
            Assert.Equal("Mobile Device", PairingService.SanitizeDeviceName("   \n\t  "));
            Assert.True(PairingService.IsValidDeviceId("abc-123_XYZ"));
            Assert.False(PairingService.IsValidDeviceId("bad:id\n"));
        }
    }
}
