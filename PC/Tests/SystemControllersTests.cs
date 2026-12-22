using System;
using System.Text;

namespace ProPcRemote.Tests
{
    public class SystemControllersTests
    {
        [Fact]
        public void NightLight_CloudStoreBlob_TogglesBetween41And43BytesWithCorrectFlags()
        {
            // Sample Windows 10/11 CloudStore OFF state blob (41 bytes, byte[18] == 0x13)
            byte[] offBlob = new byte[]
            {
                0x43, 0x42, 0x01, 0x00, 0x0A, 0x02, 0x01, 0x00, 0x2A, 0x06,
                0xD5, 0x9F, 0xFA, 0xD7, 0x06, 0x2A, 0x2B, 0x0E,
                0x13, // byte 18: OFF (0x13)
                0x43, 0x42, 0x01, 0x00,
                0xD0, 0x0A, 0x02, 0xC6, 0x14, 0xE9, 0xCA, 0xD7, 0x9C, 0xAE,
                0xFD, 0xDD, 0xEE, 0x01, 0x00, 0x00, 0x00, 0x00
            };
            Assert.Equal(41, offBlob.Length);
            Assert.False(SystemController.IsNightLightOnData(offBlob));

            byte[] onBlob = SystemController.ToggleNightLightData(offBlob);
            Assert.Equal(43, onBlob.Length);
            Assert.True(SystemController.IsNightLightOnData(onBlob));
            Assert.Equal(0x15, onBlob[18]);
            Assert.Equal(0x10, onBlob[23]);
            Assert.Equal(0x00, onBlob[24]);
            Assert.Equal(0xD0, onBlob[25]);
            Assert.NotEqual(offBlob[10], onBlob[10]);

            byte[] roundTripOff = SystemController.ToggleNightLightData(onBlob);
            Assert.Equal(41, roundTripOff.Length);
            Assert.False(SystemController.IsNightLightOnData(roundTripOff));
            Assert.Equal(0x13, roundTripOff[18]);
            Assert.Equal(0xD0, roundTripOff[23]);
        }

        [Fact]
        public void RadioToggleScript_UsesWinRtRadioApiInsteadOfInvalidMarshalMethod()
        {
            string btScript = SystemController.BuildRadioTogglePowerShellScript("Bluetooth");
            string wifiScript = SystemController.BuildRadioTogglePowerShellScript("WiFi");

            Assert.DoesNotContain("GetTypeForCLSID", btScript, StringComparison.OrdinalIgnoreCase);
            Assert.Contains("Windows.Devices.Radios.Radio", btScript, StringComparison.Ordinal);
            Assert.Contains("RadioKind]::Bluetooth", btScript, StringComparison.Ordinal);
            Assert.Contains("RadioKind]::WiFi", wifiScript, StringComparison.Ordinal);
        }
    }
}
