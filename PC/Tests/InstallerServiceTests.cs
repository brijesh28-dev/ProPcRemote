using ProPcRemote.Backend;

namespace ProPcRemote.Tests
{
    public class InstallerServiceTests
    {
        [Theory]
        [InlineData(@"C:\Program Files\Pro PC Remote", true)]
        [InlineData(@"C:\Program Files\ProPcRemote\", true)]
        [InlineData(@"D:\Apps\Pro PC Remote", true)]
        [InlineData(@"C:\", false)]
        [InlineData(@"C:\Program Files", false)]
        [InlineData(@"C:\Program Files\", false)]
        [InlineData(@"C:\Windows", false)]
        [InlineData(@"C:\Users\alice\Downloads", false)]
        [InlineData("", false)]
        [InlineData(null, false)]
        public void IsSafeInstallDir_ValidatesTargetDirectory(string? path, bool expected)
        {
            Assert.Equal(expected, InstallerService.IsSafeInstallDir(path));
        }

        [Fact]
        public void BuildSelfDeleteScript_WaitsStopsDuplicatesAndRetriesWithoutTimeout()
        {
            string script = InstallerService.BuildSelfDeleteScript(12345, @"C:\Program Files\Pro PC Remote");

            // Must wait for the current process PID to exit
            Assert.Contains("12345", script);
            // Must stop any duplicate/sibling ProPcRemote.exe instances before deleting
            Assert.Contains("taskkill /F /T /IM ProPcRemote.exe", script);
            // Must NOT use timeout.exe (fails when stdin is redirected)
            Assert.DoesNotContain("timeout /T", script, StringComparison.OrdinalIgnoreCase);
            // Must use ping-based sleep + retry loop around rd /s /q
            Assert.Contains("ping -n 2 127.0.0.1", script);
            Assert.Contains("rd /s /q \"C:\\Program Files\\Pro PC Remote\"", script);
            Assert.Contains("if not exist \"C:\\Program Files\\Pro PC Remote\" goto done", script);
            Assert.Contains("set /a tries+=1", script);
            Assert.Contains("if %tries% GEQ 15 goto done", script);
            Assert.Contains("del \"%~f0\"", script);
        }
    }
}
