# GGeo Client

Mobile GPS location spoofer for iPhone and iPad. Talks to your iOS devices
over USB or WiFi and simulates their location, managed from a web UI and a
central GGeo host.

## One-click install (recommended)

Downloads and installs everything needed, then opens the app setup.

**Windows 11 (x64)**

Download these two files into the same folder and double-click
`Install-GGEO.bat` (it asks for Administrator once):

- [`Install-GGEO.bat`](Install-GGEO.bat)
- [`Install-GGEO.ps1`](Install-GGEO.ps1)

It installs: VC++ Redist, Python 3.13, Git for Windows, the Apple device
driver, then GGeo itself.

**macOS 11+**

```bash
curl -fsSLO https://raw.githubusercontent.com/gproject2112/ggeo-client-dist/main/Install-GGEO.command && bash Install-GGEO.command
```

Both installers skip what is already installed, resume safely after a
failure, and log to `ggeo-install.log`.

## Manual install

```bash
git clone https://github.com/gproject2112/ggeo-client-dist ggeo-client
cd ggeo-client
```

- macOS: open `GGeo.command`
- Windows: run `GGeo.bat` as Administrator
