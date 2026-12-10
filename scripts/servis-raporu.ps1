# Windows servis ve VoIP sunucusu raporu
$sunucu = "192.168.1.100"
$rapor = "servis-raporu-$(Get-Date -Format yyyyMMdd-HHmm).txt"

"=== Servis Raporu: $(Get-Date) ===" | Out-File $rapor

"`n--- VoIP sunucusu erisimi ---" | Out-File $rapor -Append
$ping = Test-Connection -ComputerName $sunucu -Count 2 -Quiet
"Ping ($sunucu): $ping" | Out-File $rapor -Append
$ssh = Test-NetConnection -ComputerName $sunucu -Port 22 -WarningAction SilentlyContinue
"SSH portu (22/tcp) acik mi: $($ssh.TcpTestSucceeded)" | Out-File $rapor -Append

"`n--- Durmus otomatik servisler ---" | Out-File $rapor -Append
Get-Service | Where-Object { $_.Status -eq 'Stopped' -and $_.StartType -eq 'Automatic' } |
    Select-Object Name, DisplayName | Out-File $rapor -Append

"`n--- Son 10 sistem hatasi ---" | Out-File $rapor -Append
Get-WinEvent -FilterHashtable @{LogName='System'; Level=2} -MaxEvents 10 -ErrorAction SilentlyContinue |
    Select-Object TimeCreated, Id, ProviderName, Message | Format-List | Out-File $rapor -Append

Write-Output "Rapor olusturuldu: $rapor"