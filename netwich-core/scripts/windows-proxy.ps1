# Netwich Windows System Proxy Helper (no admin required for current user)
# Usage:
#   .\windows-proxy.ps1 enable  -Port 1080
#   .\windows-proxy.ps1 enable  -Port 1080 -IncludeHttp
#   .\windows-proxy.ps1 disable

param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet("enable", "disable", "status")]
    [string]$Action,

    [int]$Port = 1080,
    [string]$HostAddr = "127.0.0.1",
    [switch]$IncludeHttp
)

$ErrorActionPreference = "Stop"
$RegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
$StateDir = Join-Path $env:APPDATA "Netwich"
$StateFile = Join-Path $StateDir "proxy_backup.json"

$NotifyCode = @"
using System;
using System.Runtime.InteropServices;
public static class WinInetRefresh {
    [DllImport("wininet.dll", SetLastError = true)]
    public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);
    public static void Refresh() {
        InternetSetOption(IntPtr.Zero, 39, IntPtr.Zero, 0); // INTERNET_OPTION_SETTINGS_CHANGED
        InternetSetOption(IntPtr.Zero, 37, IntPtr.Zero, 0); // INTERNET_OPTION_REFRESH
    }
}
"@
Add-Type -TypeDefinition $NotifyCode -ErrorAction SilentlyContinue

switch ($Action) {
    "status" {
        $cur = Get-ItemProperty -Path $RegPath
        Write-Output "ProxyEnable:   $($cur.ProxyEnable)"
        Write-Output "ProxyServer:   $($cur.ProxyServer)"
        Write-Output "ProxyOverride: $($cur.ProxyOverride)"
    }
    "enable" {
        New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
        if (-not (Test-Path $StateFile)) {
            $cur = Get-ItemProperty -Path $RegPath
            @{
                ProxyEnable   = $cur.ProxyEnable
                ProxyServer   = $cur.ProxyServer
                ProxyOverride = $cur.ProxyOverride
            } | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
        }

        $proxyStr = if ($IncludeHttp) {
            "http=${HostAddr}:${Port};https=${HostAddr}:${Port};socks=${HostAddr}:${Port}"
        } else {
            "socks=${HostAddr}:${Port}"
        }
        $bypass = "localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>"

        Set-ItemProperty -Path $RegPath -Name ProxyEnable -Value 1 -Type DWord
        Set-ItemProperty -Path $RegPath -Name ProxyServer -Value $proxyStr -Type String
        Set-ItemProperty -Path $RegPath -Name ProxyOverride -Value $bypass -Type String
        [WinInetRefresh]::Refresh()
        Write-Output "Netwich proxy enabled: $proxyStr"
    }
    "disable" {
        if (Test-Path $StateFile) {
            $bak = Get-Content -Path $StateFile -Raw | ConvertFrom-Json
            Set-ItemProperty -Path $RegPath -Name ProxyEnable -Value ([int]$bak.ProxyEnable) -Type DWord
            if ($null -ne $bak.ProxyServer) {
                Set-ItemProperty -Path $RegPath -Name ProxyServer -Value ([string]$bak.ProxyServer) -Type String
            } else {
                Remove-ItemProperty -Path $RegPath -Name ProxyServer -ErrorAction SilentlyContinue
            }
            if ($null -ne $bak.ProxyOverride) {
                Set-ItemProperty -Path $RegPath -Name ProxyOverride -Value ([string]$bak.ProxyOverride) -Type String
            } else {
                Remove-ItemProperty -Path $RegPath -Name ProxyOverride -ErrorAction SilentlyContinue
            }
            Remove-Item -Path $StateFile -Force -ErrorAction SilentlyContinue
        } else {
            Set-ItemProperty -Path $RegPath -Name ProxyEnable -Value 0 -Type DWord
        }
        [WinInetRefresh]::Refresh()
        Write-Output "Windows proxy settings restored."
    }
}
