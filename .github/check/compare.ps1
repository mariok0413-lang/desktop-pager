# 使い捨ての Windows の上で、デスクトップの操作を同じ手順で行い、結果を書き出す。
# 「入れる前」「最初のページ」「2ページ目」の3つで動かし、表にして比べる。ファイルは全部作り物
param([string]$Mode, [string]$Out, [string]$Exe, [string]$Only = '', [int]$Part = 1, [int]$Parts = 1)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Text; using System.Threading;
public static class M {
  [DllImport("user32.dll")] static extern bool SetProcessDPIAware(); [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint f,int x,int y,int d,UIntPtr e); [DllImport("user32.dll")] static extern void keybd_event(byte k,byte s,uint f,UIntPtr e);
  [StructLayout(LayoutKind.Sequential)] public struct P { public int X,Y; }
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(P p); [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder s,int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string c,string t); [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
  public static string Front(){var h=GetForegroundWindow();var s=new StringBuilder(99);GetClassName(h,s,99);uint p;GetWindowThreadProcessId(h,out p);return s+"/"+p;}
  public static bool CloseDialog(string t){var h=FindWindow("#32770",t);if(h==IntPtr.Zero)return false;PostMessage(h,0x10,IntPtr.Zero,IntPtr.Zero);return true;}
  public static void Init(){SetProcessDPIAware();}
  public static string At(int x,int y){var h=WindowFromPoint(new P{X=x,Y=y});var s=new StringBuilder(99);GetClassName(h,s,99);return s.ToString();}
  public static uint Pid(int x,int y){uint p;GetWindowThreadProcessId(WindowFromPoint(new P{X=x,Y=y}),out p);return p;}
  public static void Move(int x,int y){SetCursorPos(x,y);mouse_event(1,1,0,0,UIntPtr.Zero);mouse_event(1,-1,0,0,UIntPtr.Zero);Thread.Sleep(20);}
  public static void Down(){mouse_event(2,0,0,0,UIntPtr.Zero);Thread.Sleep(40);} public static void Up(){mouse_event(4,0,0,0,UIntPtr.Zero);Thread.Sleep(40);}
  public static void Click(int x,int y){Move(x,y);Thread.Sleep(80);Down();Up();} public static void Wheel(int d){mouse_event(0x800,0,0,d,UIntPtr.Zero);} public static void Right(int x,int y){Move(x,y);Thread.Sleep(80);mouse_event(8,0,0,0,UIntPtr.Zero);Thread.Sleep(40);mouse_event(16,0,0,0,UIntPtr.Zero);}
  public static void Glide(int a,int b,int c,int d,int n){for(int i=1;i<=n;i++)Move(a+(c-a)*i/n,b+(d-b)*i/n);}
  public static void Key(byte k){keybd_event(k,0,0,UIntPtr.Zero);Thread.Sleep(30);keybd_event(k,0,2,UIntPtr.Zero);}
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr p,IntPtr a,string c,string n);
  public static long List(){var v=FindWindowEx(FindWindowEx(IntPtr.Zero,IntPtr.Zero,"Progman",null),IntPtr.Zero,"SHELLDLL_DefView",null);for(var w=IntPtr.Zero;v==IntPtr.Zero&&(w=FindWindowEx(IntPtr.Zero,w,"WorkerW",null))!=IntPtr.Zero;)v=FindWindowEx(w,IntPtr.Zero,"SHELLDLL_DefView",null);return (long)FindWindowEx(v,IntPtr.Zero,"SysListView32",null);}
  public static void Combo(byte[] mods, byte k){foreach(var m in mods)keybd_event(m,0,0,UIntPtr.Zero);Thread.Sleep(30);keybd_event(k,0,(k>=0x21&&k<=0x2E)?1u:0u,UIntPtr.Zero);Thread.Sleep(30);keybd_event(k,0,((k>=0x21&&k<=0x2E)?1u:0u)|2,UIntPtr.Zero);foreach(var m in mods)keybd_event(m,0,2,UIntPtr.Zero);Thread.Sleep(350);}
  public static void Hold(byte k,bool on){keybd_event(k,0,on?0u:2u,UIntPtr.Zero);Thread.Sleep(40);}
  public static void WinD(){keybd_event(0x5B,0,0,UIntPtr.Zero);Key(0x44);keybd_event(0x5B,0,2,UIntPtr.Zero);}
}
'@
[M]::Init()
$Scr = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $W = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$Desk = [Environment]::GetFolderPath('Desktop'); $Box = 'C:\box'; $store = "$env:LOCALAPPDATA\DesktopPager"; $names = 'apple.txt', 'bear.txt', 'cat.txt', 'dog.txt', 'folder1', 'zebra.txt'
$n = 0; function Shot($name) { $script:n++; $m = New-Object Drawing.Bitmap $Scr.Width, $Scr.Height; $g = [Drawing.Graphics]::FromImage($m); $g.CopyFromScreen(0, 0, 0, 0, $m.Size); $m.Save(('{0}\{1}-{2:00}-{3}.png' -f $Out, $Mode, $script:n, $name)); $g.Dispose(); $m.Dispose() }
function Rest($s) { Start-Sleep -Milliseconds ($s * 1000) }
function Yes($b) { if ($b) { 'できる' } else { 'できない' } }
# PowerShell は大文字と小文字を区別しないので、ほかで使う $a・$t・$c とは別の名前にする
$UA = [Windows.Automation.AutomationElement]; $UT = [Windows.Automation.TreeScope]; $UC = [Windows.Automation.PropertyCondition]
function Cells { $h = @{}; foreach ($i in 1..10) { try { $b = Get-Content "$store\pages.json" -Raw | ConvertFrom-Json; foreach ($x in $b.pages[1].items) { if ($x.cell) { $h[$x.name] = @($x.cell.column, $x.cell.row) } }; break } catch { Rest .1 } }; $h }
function Spot($name) {
  if ($Mode -eq 'page') { $c = (Cells)[$name]; if (!$c) { return $null }; return , @([int](52 + ($c[0] + .5) * 104), [int](6 + ($c[1] + .35) * 112)) }
  $stem = [IO.Path]::GetFileNameWithoutExtension($name)
  foreach ($i in 1..6) {
    $h = [M]::List(); if ($h -ne 0) { foreach ($e in $UA::FromHandle([IntPtr]$h).FindAll($UT::Children, [Windows.Automation.Condition]::TrueCondition)) { if ($e.Current.Name -in $name, $stem) { $r = $e.Current.BoundingRectangle; return , @([int]($r.X + $r.Width / 2), [int]($r.Y + 24)) } } }; Rest .25 }
  $null
}
function Label($name) { $p = Spot $name; if ($Mode -eq 'page') { , @($p[0], ($p[1] + 42)) } else { , @($p[0], ($p[1] + 34)) } }
function Click($p, $wait = .6) { [M]::Click($p[0], $p[1]); Rest $wait }
function Double($p) { [M]::Move($p[0], $p[1]); Rest .1; [M]::Down(); [M]::Up(); [M]::Down(); [M]::Up(); Rest 2 }
function Drag($a, $b, $hold = .4) { [M]::Move($a[0], $a[1]); Rest .15; [M]::Down(); Rest .15; [M]::Glide($a[0], $a[1], $b[0], $b[1], 24); $t = [Environment]::TickCount + $hold * 1000; $k = 0; while ([Environment]::TickCount -lt $t) { [M]::Move($b[0] + ($k++ % 2), $b[1]) }; [M]::Up(); Rest 1.6 }
function Key($k, $mods = @()) { [M]::Combo([byte[]]$mods, [byte]$k) }
$Ctrl = 0x11; $Shift = 0x10; $Alt = 0x12
function Copied { [Windows.Forms.Clipboard]::Clear(); Key 0x43 $Ctrl; Rest .6; , @([Windows.Forms.Clipboard]::GetFileDropList() | % { Split-Path $_ -Leaf } | sort) }
function There($p) { if ($p -notmatch '^C:') { $p = "$Desk\$p" }; Test-Path $p }
function Folders { @((New-Object -ComObject Shell.Application).Windows() | ? { $_.LocationURL -or $_.LocationName }).Count }
function CloseFolders { foreach ($w in @((New-Object -ComObject Shell.Application).Windows())) { try { $w.Quit() } catch { } }; Rest .4 }
function Menu { Rest 1.8; $q = New-Object $UC ($UA::ControlTypeProperty), ([Windows.Automation.ControlType]::MenuItem); $from = if ($app) { $app.Id } else { 0 }
  if ($from) { $q2 = New-Object Windows.Automation.AndCondition $q, (New-Object $UC ($UA::ProcessIdProperty), $from); $i = $UA::RootElement.FindAll($UT::Descendants, $q2); if ($i.Count) { $q = $q2 } }
  $i = $UA::RootElement.FindAll($UT::Descendants, $q) | % { $_.Current.Name } | ? { $_ -and $_ -notin 'System', 'File', 'Edit', 'View menu' } | select -Unique; @($i) -join '、' }
function Right($p) { [M]::Right($p[0], $p[1]) }
function Reset {
  Key 27; Key 27; CloseFolders; Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process -Force
  Get-ChildItem $Desk | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue; if (Test-Path $Box) { Remove-Item $Box -Recurse -Force }; New-Item -ItemType Directory $Box | Out-Null; Rest .6
  foreach ($x in $names) { if ($x -like 'folder*') { New-Item -ItemType Directory "$Desk\$x" | Out-Null } else { Set-Content "$Desk\$x" $x } }
  if ($Mode -eq 'page') { foreach ($i in 1..40) { $c = Cells; if (@($names | ? { $c[$_] }).Count -eq $names.Count) { break }; Rest .15 }; Rest .9 } else { foreach ($i in 1..10) { if (Spot 'zebra.txt') { break }; Rest .2 }; Rest .6 }
  [Windows.Forms.Clipboard]::Clear()
}
$blank = @(700, 420)
function Top { $s = @($names | % { , (Spot $_) }); $s }
$tests = [ordered]@{
  '余白の右クリック' = { Right $blank; $m = Menu; Shot 'blank-menu'; Key 27; $m }
  'ファイルの右クリック' = { Right (Spot 'apple.txt'); $m = Menu; Shot 'file-menu'; Key 27; $m }
  'フォルダーの右クリック' = { Right (Spot 'folder1'); $m = Menu; Key 27; $m }
  '囲んで選択' = { $a = Spot 'apple.txt'; $b = Spot 'bear.txt'; $x = [Math]::Max($a[0], $b[0]) + 75; $y = [Math]::Max($a[1], $b[1]) + 60; Drag @($x, $y) @(([Math]::Min($a[0], $b[0]) - 10), ([Math]::Min($a[1], $b[1]) - 5)); Shot 'band'; $c = Copied; Yes ($c -contains 'apple.txt' -and $c -contains 'bear.txt') }
  'Ctrlクリックで追加' = { Click (Spot 'apple.txt'); [M]::Hold(0x11, $true); Click (Spot 'dog.txt'); [M]::Hold(0x11, $false); $c = Copied; Yes ($c.Count -eq 2) }
  'Ctrl+Aですべて選択' = { Click (Spot 'apple.txt'); Key 0x41 $Ctrl; $c = Copied; Yes ($c.Count -ge $names.Count) }
  '矢印キーで移動' = { Click (Spot 'bear.txt'); Key 0x28; $a = Copied; Key 0x26; $b = Copied; Yes ($a.Count -eq 1 -and "$a" -ne 'bear.txt' -and "$b" -eq 'bear.txt') }
  '文字を打って選択' = { Click (Spot 'apple.txt'); Key 0x5A; $c = Copied; Yes ("$c" -eq 'zebra.txt') }
  'F2で名前の変更' = { Click (Spot 'apple.txt'); Key 0x71; Rest .8; Shot 'rename'; [Windows.Forms.SendKeys]::SendWait('xx{ENTER}'); Rest 1.2; Yes ((There 'xx.txt') -and !(There 'apple.txt')) }
  '名前をゆっくりクリックして変更' = { Click (Label 'apple.txt') 1.5; Click (Label 'apple.txt') 1.8; Shot 'slow'; [Windows.Forms.SendKeys]::SendWait('xx{ENTER}'); Rest 1.2; Yes (There 'xx.txt') }
  'ダブルクリックで開く' = { $n0 = Folders; Double (Spot 'folder1'); Yes ((Folders) -gt $n0) }
  'Enterで開く' = { $n0 = Folders; Click (Spot 'folder1'); Key 13; Rest 2; Yes ((Folders) -gt $n0) }
  'Alt+Enterでプロパティ' = { Click (Spot 'apple.txt'); Key 13 $Alt; Rest 1.5; Shot 'properties'; $ok = [M]::CloseDialog('apple.txt Properties') -or [M]::CloseDialog('apple Properties'); Yes $ok }
  'Ctrl+C・Ctrl+Vで複製' = { Click (Spot 'apple.txt'); Key 0x43 $Ctrl; Rest .4; Key 0x56 $Ctrl; Rest 1.5; Yes ((Get-ChildItem $Desk).Count -eq $names.Count + 1) }
  'ほかからコピーして貼り付け' = { Set-Content "$Box\paste.txt" x; $l = New-Object Collections.Specialized.StringCollection; [void]$l.Add("$Box\paste.txt"); Click $blank; [Windows.Forms.Clipboard]::SetFileDropList($l); Key 0x56 $Ctrl; Rest 1.5; Yes (There 'paste.txt') }
  'Ctrl+Xで切り取り' = { Click (Spot 'apple.txt'); Key 0x58 $Ctrl; Rest .6; $d = [Windows.Forms.Clipboard]::GetDataObject(); $s = if ($d) { $d.GetData('Preferred DropEffect') }; Yes ($s -and ($s.ReadByte() -band 2)) }
  'Deleteでごみ箱、Ctrl+Zで戻す' = { Click (Spot 'apple.txt'); Key 0x2E; Rest 1.5; $gone = !(There 'apple.txt'); Key 0x5A $Ctrl; Rest 2; "捨てる：$(Yes $gone)、戻す：$(Yes (There 'apple.txt'))" }
  'Ctrl+Shift+Nで新しいフォルダー' = { Click $blank; Key 0x4E @($Ctrl, $Shift); Rest 1.3; Shot 'new-folder'; [Windows.Forms.SendKeys]::SendWait('xx{ENTER}'); Rest 1.2; "作る：$(Yes ((Get-ChildItem $Desk).Count -eq $names.Count + 1))、続けて名前を付ける：$(Yes (There 'xx'))" }
  'フォルダーの中へドラッグ' = { Drag (Spot 'apple.txt') (Spot 'folder1'); Yes ((There 'folder1\apple.txt') -and !(There 'apple.txt')) }
  'Ctrlを押しながらフォルダーへ（コピー）' = { $a = Spot 'apple.txt'; $b = Spot 'folder1'; [M]::Move($a[0], $a[1]); [M]::Down(); [M]::Glide($a[0], $a[1], $b[0], $b[1], 20); [M]::Hold(0x11, $true); Rest .3; [M]::Move($b[0] + 1, $b[1]); Rest .2; [M]::Up(); Rest .3; [M]::Hold(0x11, $false); Rest 1.3; Yes ((There 'folder1\apple.txt') -and (There 'apple.txt')) }
  'まとめてフォルダーへ' = { Click (Spot 'apple.txt'); [M]::Hold(0x11, $true); Click (Spot 'bear.txt'); [M]::Hold(0x11, $false); Drag (Spot 'bear.txt') (Spot 'folder1'); Yes ((There 'folder1\apple.txt') -and (There 'folder1\bear.txt')) }
  'ごみ箱へドラッグ' = { $b = if ($Mode -eq 'page') { Spot '::{645FF040-5081-101B-9F08-00AA002F954E}' } else { Spot 'Recycle Bin' }; if (!$b) { 'ごみ箱が見つからない' } else { Drag (Spot 'apple.txt') $b; Yes (!(There 'apple.txt')) } }
  'アイコンを動かす' = { Drag (Spot 'dog.txt') @(580, 300); $p = Spot 'dog.txt'; Yes ([Math]::Abs($p[0] - 580) -lt 110 -and [Math]::Abs($p[1] - 300) -lt 110) }
  'ウィンドウへドラッグ' = { Start-Process explorer $Box; Rest 3; $w = @((New-Object -ComObject Shell.Application).Windows())[-1]; $w.Left = 450; $w.Top = 150; $w.Width = 560; $w.Height = 480; Rest .8; Shot 'window'; Drag (Spot 'apple.txt') @(880, 520) .8; Yes ((There "$Box\apple.txt") -and !(There 'apple.txt')) }
  'ウィンドウからドラッグ' = { Set-Content "$Box\inside.txt" x; Start-Process explorer $Box; Rest 3; $w = @((New-Object -ComObject Shell.Application).Windows())[-1]; $w.Left = 450; $w.Top = 120; $w.Width = 560; $w.Height = 400; Rest .8; $e = $UA::RootElement.FindAll($UT::Descendants, (New-Object $UC ($UA::ControlTypeProperty), ([Windows.Automation.ControlType]::ListItem))) | ? { $_.Current.Name -like 'inside*' } | select -First 1; if (!$e) { 'ファイルが見つからない' } else { $r = $e.Current.BoundingRectangle; Drag @([int]($r.X + 40), [int]($r.Y + $r.Height / 2)) @(500, 640) .8; Yes (There 'inside.txt') } }
  'Ctrl+Yでやり直す' = { Click (Spot 'apple.txt'); Key 0x2E; Rest 1.5; Key 0x5A $Ctrl; Rest 2; $b = There 'apple.txt'; Key 0x59 $Ctrl; Rest 2; Yes ($b -and !(There 'apple.txt')) }
  'Escで選択を外す' = { Click (Spot 'apple.txt'); $a = Copied; Key 27; Key 27; $b = Copied; Yes ($a.Count -eq 1 -and $b.Count -eq 0) }
  'Ctrl+ホイールで大きさ' = { $a = Spot 'zebra.txt'; [M]::Move($blank[0], $blank[1]); Click $blank; [M]::Hold(0x11, $true); foreach ($i in 1..3) { [M]::Wheel(120); Rest .2 }; [M]::Hold(0x11, $false); Rest 1.5; Shot 'wheel'; $b = Spot 'zebra.txt'; $r = if ($Mode -eq 'page') { '写真で確認' } else { Yes ($a -and $b -and ([Math]::Abs($a[1] - $b[1]) + [Math]::Abs($a[0] - $b[0])) -gt 20) }; [M]::Hold(0x11, $true); foreach ($i in 1..3) { [M]::Wheel(-120); Rest .2 }; [M]::Hold(0x11, $false); Rest 1; $r }
  'F5で最新の情報' = { Click $blank; Set-Content "$Desk\later.txt" x; Key 0x74; Rest 1.5; Yes ($null -ne (Spot 'later.txt')) }
  'アプリの上へドラッグして開く' = { $s = (New-Object -ComObject WScript.Shell).CreateShortcut("$Desk\Note.lnk"); $s.TargetPath = "$env:windir\System32\notepad.exe"; $s.Save(); Rest 2.5; $p = if ($Mode -eq 'page') { Spot 'Note.lnk' } else { Spot 'Note' }; Drag (Spot 'apple.txt') $p; Rest 2.5; $t = @(Get-Process notepad* -ErrorAction SilentlyContinue | % MainWindowTitle) -join '/'; Yes ($t -match 'apple' -and (There 'apple.txt')) }
  'Win+Mですべて最小化' = { Start-Process notepad; Rest 2.5; $w0 = [M]::Front(); Key 0x4D 0x5B; Rest 1.5; Yes ([M]::Front() -ne $w0) }
  'Win+Dでデスクトップを表示' = { $p = Start-Process notepad -PassThru; Rest 2.5; $w0 = [M]::Front(); [M]::WinD(); Rest 2; $w1 = [M]::Front(); [M]::WinD(); Rest 2; $w2 = [M]::Front(); Yes ($w0 -ne $w1 -and $w0 -eq $w2) }
  'デスクトップでAlt+F4' = { Click $blank; Key 0x73 $Alt; Rest 2; Shot 'alt-f4'; $t = ($UA::RootElement.FindAll($UT::Children, [Windows.Automation.Condition]::TrueCondition) | % { $_.Current.Name }) -join '/'; Key 27; Rest .5; Yes ($t -match 'Shut Down') }
}
(New-Object -ComObject Shell.Application).MinimizeAll(); Rest 1.5; foreach ($i in 1..4) { foreach ($t in 'Performance Options', 'System Properties', 'Virtual Memory') { [void][M]::CloseDialog($t) }; Rest .6 }
Reset
if ($Mode -ne 'before') {
  New-Item -ItemType Directory -Force $store | Out-Null; $list = if ($Mode -eq 'page') { @($names | % { @{ name = $_ } }) + @(@{ name = '::{645FF040-5081-101B-9F08-00AA002F954E}' }) } else { @() }
  @{ pages = @(@{ id = [guid]::NewGuid(); name = 'デスクトップ'; color = 0; items = @() }, @{ id = [guid]::NewGuid(); name = 'ページ 2'; color = 1; items = @($list) }); current = [int]($Mode -eq 'page'); isOn = $true } | ConvertTo-Json -Depth 6 | Set-Content "$store\pages.json"
  $app = Start-Process $Exe '/autostart' -PassThru -RedirectStandardError "$Out\err.txt"; Rest 7
}
Shot 'start'; $result = @()
$at = 0; $seen = 0
foreach ($name in $tests.Keys) {
  # 何台かで分けて、同時に進める
  if ([Math]::Floor($at++ * $Parts / $tests.Count) -ne $Part - 1 -or ($Only -and $name -notmatch $Only)) { continue }
  if ($app -and $app.HasExited) { "アプリが落ちた：$name"; Get-Content "$Out\err.txt" | select -First 15; break }
  try { Reset; $r = "$(& $tests[$name])" } catch { $r = "止まった：$_" } finally { [M]::Up(); [M]::Hold(0x11, $false) }
  "$name → $r"; $result += , @($name, $r); if ($r -match 'できない|止まった') { Shot 'ng' }; if ($app) { Get-Content "$Out\err.txt" -ErrorAction SilentlyContinue | select -Skip $seen | select -First 12 | % { "    $_" }; $seen = @(Get-Content "$Out\err.txt" -ErrorAction SilentlyContinue).Count }
}
ConvertTo-Json @($result) -Depth 4 | Set-Content "$Out\$Mode-$Part.json"; if ($app -and !$app.HasExited) { Stop-Process -Id $app.Id -Force }; exit 0
