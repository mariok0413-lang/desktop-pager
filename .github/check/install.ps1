# 入れる・更新・削除を動かして、本物のデスクトップのアイコンが戻るかまで確かめる（使い捨ての Windows 専用）
param([string]$Setup, [string]$Version, [string]$Out)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient, UIAutomationTypes
$script:failed = 0
function Say($t) { $t | Tee-Object "$Out\log.txt" -Append | Out-Host }
function Check($name, $ok) { if ($ok) { Say "OK $name" } else { Say "NG $name"; $script:failed++ } }
function Shot($name) { $s = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $b = New-Object Drawing.Bitmap $s.Width, $s.Height; $g = [Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size); $b.Save("$Out\$name.png"); $g.Dispose(); $b.Dispose() }
function Wait-For($seconds, $test) { foreach ($i in 1..($seconds * 2)) { if (& $test) { return $true }; Start-Sleep -m 500 }; $false }
function Press($process, $names) {
  $script:hit = $null
  $c = New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty), $process
  $null = Wait-For 20 { foreach ($w in [Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $c)) { foreach ($e in $w.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)) {
    if ($names -contains $e.Current.Name -and @([Windows.Automation.ControlType]::Button, [Windows.Automation.ControlType]::RadioButton) -contains $e.Current.ControlType -and $e.Current.IsEnabled -and -not $e.Current.IsOffscreen) { $script:hit = $e; return $true } } }; $false }
  if (-not $script:hit) { Say "NG ボタンが見つからない：$names"; Shot 'missing-button'; throw 'ボタンが見つからない' }
  if ($script:hit.Current.ControlType -eq [Windows.Automation.ControlType]::RadioButton) { $script:hit.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select() }
  # 押した瞬間に画面が閉じると、押せていても返事が取れずにエラーになる。押せたかどうかは、この後の確認で見る
  else { try { $script:hit.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() } catch { Say "（押した時の返事なし：$names）" } }
  $script:hit = $null
}
# 本物のアイコンが隠れていれば 1、出ていれば 0
Add-Type -ReferencedAssemblies Microsoft.CSharp, System.Runtime.InteropServices, System.Linq.Expressions, System.Runtime, System.Console -TypeDefinition @'
using System; using System.Runtime.InteropServices;
[ComImport, Guid("6D5140C1-7436-11CE-8034-00AA006009FA"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ISvc { [PreserveSig] int QueryService(ref Guid s, ref Guid r, out IntPtr o); }
public static class Real {
  delegate int V(IntPtr t,out IntPtr v); delegate int G(IntPtr t,out uint f);
  static T F<T>(IntPtr o,int n){return Marshal.GetDelegateForFunctionPointer<T>(Marshal.ReadIntPtr(Marshal.ReadIntPtr(o),n*IntPtr.Size));}
  public static int Hidden(){ try { dynamic w=Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("9BA05972-F6A8-11CF-A442-00A0C90A8F39"))); int h; object l=0,r=null; object d=w.FindWindowSW(ref l,ref r,8,out h,1);
    Guid t=new Guid("4C96BE40-915C-11CF-99D3-00AA004AE837"),s=new Guid("000214E2-0000-0000-C000-000000000046"),f2=new Guid("1AF3A467-214F-4298-908E-06B03E0B39F9");
    IntPtr b,v,f; ((ISvc)d).QueryService(ref t,ref s,out b); F<V>(b,15)(b,out v); Marshal.QueryInterface(v,in f2,out f); uint n; F<G>(f,25)(f,out n); return (n&0x1000)!=0?1:0; } catch (Exception e) { Console.WriteLine(e.Message); return -1; } }
}
'@
$dir = "$env:LOCALAPPDATA\Programs\DesktopPager"; $exe = "$dir\DesktopPager.exe"; $data = "$env:LOCALAPPDATA\DesktopPager"
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; $reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DesktopPager'
$link = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\DesktopPager.lnk"
function Running { @(Get-Process DesktopPager -ErrorAction SilentlyContinue) }
function Auto { (Get-ItemProperty $run -ErrorAction SilentlyContinue).DesktopPager }
function Working { (Running).Count -eq 2 -and [Real]::Hidden() -eq 1 } # 本体と見張り役が動き、本物のアイコンを隠している
function Uninstall { $p = Start-Process "$dir\uninstall.exe" -ArgumentList '/uninstall' -PassThru; Start-Sleep 3; Press $p.Id @('アンインストール', 'Uninstall') }

try {
(New-Object -ComObject Shell.Application).MinimizeAll()
1..5 | % { 'x' | Set-Content "$([Environment]::GetFolderPath('Desktop'))\見本 $_.txt" }
Check '最初は本物のアイコンが出ている' ([Real]::Hidden() -eq 0)

# 本物のアイコンを隠すのは、2ページ目を開いている時だけ。2ページ目を開いた所から始まるようにしておく
New-Item -ItemType Directory -Force $data | Out-Null
@{ pages = @(@{ id = [guid]::NewGuid(); name = 'デスクトップ'; color = 0; items = @() }, @{ id = [guid]::NewGuid(); name = 'ページ 2'; color = 1; items = @(@{ name = '見本 1.txt' }) }); current = 1; isOn = $true } | ConvertTo-Json -Depth 6 | Set-Content "$data\pages.json"

# 1. 画面のボタンを押す、普通の入れ方
$p = Start-Process $Setup -PassThru; Start-Sleep 5; Shot '1-install'
Press $p.Id @('インストール', 'Install'); Start-Sleep 5; Shot '2-done'
Press $p.Id @('完了', 'Done')
Check '入れた後に開き、本物のアイコンを隠す' (Wait-For 40 { Working })
Check '本体の版' ((Get-Item $exe).VersionInfo.FileVersion -like "$Version*")
Check '「アプリと機能」の版' ((Get-ItemProperty $reg).DisplayVersion -eq $Version)
Check '自動起動は、最初はオフ' (-not (Auto))
Check 'スタートメニューにある' (Test-Path $link)
Start-Sleep 3; Shot '3-running'

# 2. 動いているまま更新する。入れ替えの間は、本物のアイコンが戻っている
Set-ItemProperty $run DesktopPager "`"$exe`" /autostart"
$old = (Running).Id; $when = (Get-Item $exe).LastWriteTimeUtc; $back = $false
[IO.File]::WriteAllText("$data\mark.txt", 'x') # 設定のフォルダに触らないことの目印
$p = Start-Process $Setup -ArgumentList '/update' -PassThru
$clock = [Diagnostics.Stopwatch]::StartNew()
while (-not $p.HasExited -and $clock.Elapsed.TotalSeconds -lt 60) { if ([Real]::Hidden() -eq 0) { $back = $true }; Start-Sleep -m 60 }
Check '入れ替えの間は、本物のアイコンが戻る' $back
Check '更新が終わり、新しい方が動く' ((Wait-For 40 { Working }) -and -not ((Running).Id | ? { $old -contains $_ }))
Check '本体が入れ替わった' ((Get-Item $exe).LastWriteTimeUtc -gt $when)
Check '自動起動がそのまま' ((Auto) -eq "`"$exe`" /autostart")
Check '古い本体が残っていない' (-not (Test-Path "$exe.old"))
Check 'ページの設定が残る' ((Test-Path "$data\pages.json") -and (Test-Path "$data\mark.txt"))
Shot '4-updated'

# 3. 動いているまま削除する
Uninstall
Check '削除で本体が消える' (Wait-For 50 { -not (Test-Path $dir) })
Check '本体も見張り役も止まる' ((Running).Count -eq 0)
Check '本物のアイコンが戻る' ([Real]::Hidden() -eq 0)
Check '登録とショートカットと自動起動が消える' (-not (Test-Path $reg) -and -not (Test-Path $link) -and -not (Auto))
Check 'ページの設定は残る' ((Test-Path "$data\pages.json") -and (Test-Path "$data\mark.txt"))
Shot '5-uninstalled'

# 4. 本体も見張り役も急に落ちて、本物のアイコンが隠れたままの時。削除すれば戻る
$p = Start-Process $Setup -ArgumentList '/update' -PassThru
Check '入れ直せる' (Wait-For 60 { $p.HasExited -and (Working) })
$new = Running | Sort-Object StartTime -Descending # 見張り役を先に止めて、戻せないようにする
$new | Stop-Process -Force; Start-Sleep 2
Check '（準備）隠れたまま残っている' ([Real]::Hidden() -eq 1)
Uninstall
Check '落ちた後でも、削除で本体が消える' (Wait-For 50 { -not (Test-Path $dir) })
Check '落ちた後でも、本物のアイコンが戻る' ([Real]::Hidden() -eq 0)
} catch { $script:failed++; Say "止まった：$_"; Say $_.ScriptStackTrace; Shot 'stopped' }
Say "失敗：$script:failed"
if ($script:failed) { exit 1 }
