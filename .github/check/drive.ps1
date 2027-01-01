param([string]$Out, [string]$Exe, [string]$Root)
$ErrorActionPreference = 'Stop'; $script:bad = 0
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
  public static void Click(int x,int y){Move(x,y);Thread.Sleep(80);Down();Up();} public static void Right(int x,int y){Move(x,y);Thread.Sleep(80);mouse_event(8,0,0,0,UIntPtr.Zero);Thread.Sleep(40);mouse_event(16,0,0,0,UIntPtr.Zero);}
  public static void Glide(int a,int b,int c,int d,int n){for(int i=1;i<=n;i++)Move(a+(c-a)*i/n,b+(d-b)*i/n);}
  public static void Key(byte k){keybd_event(k,0,0,UIntPtr.Zero);Thread.Sleep(30);keybd_event(k,0,2,UIntPtr.Zero);}
  public static void WinD(){keybd_event(0x5B,0,0,UIntPtr.Zero);Key(0x44);keybd_event(0x5B,0,2,UIntPtr.Zero);}
}
'@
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
[M]::Init()
$screen = [Windows.Forms.Screen]::PrimaryScreen; $Scr = $screen.Bounds; $W = $screen.WorkingArea; "画面 $Scr 使える範囲 $W"
$n = 0
function Shot($name) { $script:n++; $m = New-Object Drawing.Bitmap $Scr.Width, $Scr.Height; $g = [Drawing.Graphics]::FromImage($m); $g.CopyFromScreen(0, 0, 0, 0, $m.Size); $m.Save(('{0}\{1:00}-{2}.png' -f $Out, $script:n, $name)); $g.Dispose(); $m.Dispose() }
$store = "$env:LOCALAPPDATA\DesktopPager"
function Board { foreach ($i in 1..20) { try { return Get-Content "$store\pages.json" -Raw -ErrorAction Stop | ConvertFrom-Json } catch { Start-Sleep -Milliseconds 100 } } }
function State { $b = Board; "開いている=$($b.current) " + (($b.pages | % { "$($_.name)[$($_.items.Count)]" }) -join ' ') + " オン=$($b.isOn)" }
function Place($name) { $b = Board; for ($p = 0; $p -lt $b.pages.Count; $p++) { foreach ($i in $b.pages[$p].items) { if ($i.name -eq $name) { return "$p,$($i.cell.column),$($i.cell.row)" } } }; 'ない' }
function Named($p, $c, $r) { (Board).pages[$p].items | ? { $_.cell.column -eq $c -and $_.cell.row -eq $r } | select -First 1 -Expand name }
function Check($what, $ok, $more = '') { if (!$ok) { $script:bad++ }; "$(if ($ok) { 'OK ' } else { 'NG ' }) $what $more" }
function Rest($s) { Start-Sleep -Milliseconds ($s * 1000) }
function At($c, $r) { , @([int](52 + ($c + .5) * 104), [int](6 + ($r + .4) * 112)) }
function Find($name) {
  $c = New-Object Windows.Automation.AndCondition (New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::NameProperty), $name), (New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty), $app.Id)
  foreach ($i in 1..10) { $e = [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants, $c) | ? { $_.Current.BoundingRectangle.Width -gt 0 -and !$_.Current.IsOffscreen } | select -Last 1; if ($e) { $r = $e.Current.BoundingRectangle; return , @([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2), $r) }; Rest .2 }
  throw "見つからない：$name"
}
function Drag($a, $b, $wait = .2, $then = $null, $shot = $null) {
  [M]::Move($a[0], $a[1]); Rest .1; [M]::Down(); [M]::Glide($a[0], $a[1], $a[0] + 30, $a[1] + 30, 8); Rest .5; [M]::Glide($a[0] + 30, $a[1] + 30, $b[0], $b[1], 15)
  $t = [Environment]::TickCount + $wait * 1000; $k = 0; while ([Environment]::TickCount -lt $t) { [M]::Move($b[0] + ($k++ % 2), $b[1]) }
  if ($shot) { Shot $shot }; if ($then) { [M]::Glide($b[0], $b[1], $then[0], $then[1], 15); Rest .2 }; [M]::Up(); Rest .9
}
function Click($p) { [M]::Click($p[0], $p[1]); Rest .8 }

try {
(New-Object -ComObject Shell.Application).MinimizeAll(); Rest 1.5
# この Windows が起動した時に出す「一時的なページングファイル」のお知らせ。真ん中に居座り、アイコンを落とす場所をふさぐことがある
foreach ($i in 1..8) { $hit = $false; foreach ($t in 'Performance Options', 'System Properties', 'Virtual Memory') { if ([M]::CloseDialog($t)) { "Windows のお知らせを閉じた：$t"; $hit = $true } }; Rest .6; if (!$hit -and $i -gt 2) { break } }
function GapMenu { $gap = @(20, 300); [M]::Move($gap[0], $gap[1]); Rest .3; [M]::Right($gap[0], $gap[1]); foreach ($i in 1..24) { Rest .25; foreach ($dy in 20, -20) { $k = [M]::At($gap[0] + 25, $gap[1] + $dy); if ($k -eq '#32768' -or $k -like '*PopupWindowSiteBridge') { return "出た $k $($i * 250)ms" } } }; "出ない $([M]::At($gap[0] + 25, $gap[1] + 20)) 一番前=$([M]::Front())" }
"動かす前の余白：$(GapMenu)"; Shot 'gap-before'; [M]::Key(27); Rest .5
# 最初のページは本物のデスクトップ。2ページ目に30個、3ページ目に10個を入れた所から始める
function Files($a) { @($a | % { @{ name = "sample file $_.txt" } }) }
New-Item -ItemType Directory -Force $store | Out-Null
@{ pages = @(@{ id = [guid]::NewGuid(); name = 'デスクトップ'; color = 0; items = @(Files (41..55)) + @(@{ name = '::{645FF040-5081-101B-9F08-00AA002F954E}' }) }, @{ id = [guid]::NewGuid(); name = 'ページ 2'; color = 1; items = @(Files (1..30)) }, @{ id = [guid]::NewGuid(); name = 'ページ 3'; color = 2; items = @(Files (31..40)) }); current = 1; isOn = $true } | ConvertTo-Json -Depth 6 | Set-Content "$store\pages.json"
$env:DESKTOPPAGER_FOLDER = $Root; $env:DESKTOPPAGER_REVIEW_URL = 'http://127.0.0.1:8765/'; Shot 'before'
$app = Start-Process $Exe '/autostart' -PassThru -RedirectStandardError "$Out\err.txt"; foreach ($i in 1..40) { if ((Test-Path "$store\pages.json") -and [Real]::Hidden() -eq 1) { break }; Rest .3 }
$clock = [Diagnostics.Stopwatch]::StartNew(); while ($clock.Elapsed.TotalSeconds -lt 15 -and !$app.HasExited -and [M]::Pid(20, 300) -eq $app.Id) { Rest .1 }; "落ち着くまで $([int]$clock.ElapsedMilliseconds)ms"; Shot 'first'; Rest 3
if ($app.HasExited) { "落ちた $($app.ExitCode)"; Get-Content "$Out\err.txt"; Get-WinEvent -LogName Application -MaxEvents 5 | % Message; exit 1 }
Shot 'start'; State; Check '起動で本物を隠す' ([Real]::Hidden() -eq 1)
$b0 = Board; Check '保存したページのまま始まる' ($b0.pages.Count -eq 3 -and $b0.current -eq 1 -and $b0.pages[1].items.Count -ge 30)
"起動した直後の余白：$(GapMenu)"; [M]::Key(27); Rest .5; $icon = At 1 1; Check 'アイコンは自分の窓' ([M]::Pid($icon[0], $icon[1]) -eq $app.Id) ([M]::At($icon[0], $icon[1])); $gap = @(20, 300); Check '何もない所は本物のデスクトップ' ([M]::At($gap[0], $gap[1]) -in 'SysListView32', 'SHELLDLL_DefView', 'Progman', 'WorkerW') ([M]::At($gap[0], $gap[1]))

$a = Named 1 0 0; Drag (At 0 0) (At 3 2); Check 'アイコンを別のマスへ動かす' ((Place $a) -eq '1,3,2') "$a $(Place $a)"; Shot 'dragged'
[M]::Right((At 3 2)[0], (At 3 2)[1]); Rest .8; Shot 'icon-menu'; [M]::Key(27); Rest .5
$chip = @(($Scr.Width / 2 + 188), 25)
$a = Named 1 1 0; Drag (At 1 0) $chip .1; Check '上の一覧に落とす' ((Place $a).StartsWith('2,') -and (Board).current -eq 1) "$a $(Place $a) $(State)"
$a = Named 1 1 1; Drag (At 1 1) $chip 1 (At 6 3) 'strip-wait'; Check '上の一覧で待つとページが開く' ((Place $a) -eq '2,6,3' -and (Board).current -eq 2) "$a $(Place $a) $(State)"
Rest .5; Shot 'strip-after'; Check '終わったら一覧を片付ける' ([M]::Pid(300, 3) -ne $app.Id) ([M]::At(300, 3))
Click (Find '前のページ'); Check 'バーの ‹' ((Board).current -eq 1) (State); Click (Find '次のページ'); Check 'バーの ›' ((Board).current -eq 2) (State); Click (Find '前のページ')
$name = Find 'パネルを開く'; Drag $name @(500, 300); $p = Find 'パネルを開く'; Check 'バーを動かす' ([Math]::Abs($p[0] - 500) -lt 4 -and [Math]::Abs($p[1] - 300) -lt 4 -and (Board).current -eq 1) "$($p[0]),$($p[1])"; Shot 'bar-moved'
Check 'バーの場所を覚える' ((Get-Content "$store\settings.json" -Raw) -match 'BarX":0\.')
[M]::Right($p[0], $p[1]); Rest .8; Shot 'bar-menu'; [M]::Key(40); [M]::Key(13); Rest .8; $p = Find 'パネルを開く'; Check '最初の位置に戻す' ($p[1] -gt $W.Bottom - 60) "$($p[0]),$($p[1])"

Click $p; Shot 'panel'; $power = Find 'ページ分けを使用'; Check 'パネルが出る' ($power[0] -gt $W.Right - 308 -and $power[0] -lt $W.Right) "$($power[0]),$($power[1])"
$row = @(($W.Right - 200), (67 + 120 + 29)); $a = Named 1 2 0; Drag (At 2 0) $row .1; Check 'パネルのページへ移す' ((Place $a).StartsWith('2,')) "$a $(Place $a)"; Shot 'to-page'
$rightArrow = @(($W.Right - 316 - 23), ($W.Top + $W.Height / 2)); $leftArrow = @(23, ($W.Top + $W.Height / 2))
Click $rightArrow; Check '右の矢印' ((Board).current -eq 2) (State); Click $leftArrow; Check '左の矢印' ((Board).current -eq 1) (State)
$a = Named 1 2 1; Drag (At 2 1) $rightArrow 1 (At 4 3) 'hold'; Check '矢印の上で待ってページをまたぐ' ((Place $a) -eq '2,4,3') "$a $(Place $a) $(State)"
$c0 = (Board).pages.Count; Click (Find 'ページを追加'); Shot 'add'; Check 'ページを追加' ((Board).pages.Count -eq $c0 + 1) (State)
[Windows.Forms.SendKeys]::SendWait('game{ENTER}'); Rest .8; Check '名前を付ける' ((Board).page -ne 0 -and (Board).pages[-1].name -eq 'game') (State); Shot 'named'
$grip = @(($W.Right - 37), (67 + 180 + 29)); $a = @($grip[0], $grip[1]); [M]::Move($a[0], $a[1]); [M]::Down(); [M]::Glide($a[0], $a[1], $a[0], $a[1] - 62, 10); [M]::Up(); Rest .7; Check '並べ替え' ((Board).pages[-2].name -eq 'game') (State); Shot 'reordered'
Click (Find '設定'); Rest .6; Shot 'settings'; Click (Find 'ログイン時に自動で起動'); Rest .5; $r = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue).DesktopPager; Check '自動起動をオンにする' ($r -like '*DesktopPager.exe" /autostart') $r
Click (Find 'ログイン時に自動で起動'); Rest .5; Check '自動起動をオフに戻す' (!(Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue).DesktopPager); Click (Find '戻る'); Rest .6
# テーマ：選ぶたびに、設定・一覧・レビューの見た目と、面の色を確かめる
function Tone { $m = New-Object Drawing.Bitmap 1, 1; $g = [Drawing.Graphics]::FromImage($m); $g.CopyFromScreen($W.Right - 170, 25, 0, 0, $m.Size); $c = $m.GetPixel(0, 0); $g.Dispose(); $m.Dispose(); , @($c.R, $c.G, $c.B) }
foreach ($i in 1..9) { if ((Board).current -eq 1) { break }; Click (Find '前のページ') }
foreach ($t in @(@('ライト', 'light'), @('ダーク', 'dark'), @('ハイコントラスト', 'contrast'), @('システムに合わせる', 'system'))) {
  Click (Find '設定'); Rest .6; $l = Find 'テーマ'; Click @(($W.Right - 100), $l[1]); Rest .5; if ($t[1] -eq 'contrast') { Shot 'theme-menu' }
  Click (Find $t[0]); Rest .8; Shot "theme-$($t[1])-settings"; $c = Tone; $max = ($c | measure -Maximum).Maximum; $min = ($c | measure -Minimum).Minimum
  $right = switch ($t[1]) { 'light' { $min -gt 200 } 'dark' { $max -lt 80 } 'contrast' { [Math]::Abs($c[0] - 23) -lt 5 -and [Math]::Abs($c[1] - 25) -lt 5 -and [Math]::Abs($c[2] - 28) -lt 5 } default { $true } }
  Check "テーマ：$($t[0])" ($right -and (Get-Content "$store\settings.json" -Raw) -match "`"Theme`":`"$($t[1])`"") "$c"
  Click (Find '戻る'); Rest .6; Shot "theme-$($t[1])-pages"; if ($t[1] -eq 'system') { break }
  Click (Find '編集'); Rest .4; Shot "theme-$($t[1])-edit"; Click (Find 'キャンセル')
  Click (Find 'レビュー'); Rest .6; Click (Find '星3つ'); Click (Find ([string]'要望')); Shot "theme-$($t[1])-review"; Click (Find '戻る'); Rest .6
  $i = (Board).pages[(Board).current].items | select -First 1; if ($i -and $t[1] -ne 'dark') { $q = At $i.cell.column $i.cell.row; Drag $q @(($Scr.Width / 2), 25) .9 $q "theme-$($t[1])-strip" }
}
Click (Find 'レビュー'); Rest .6; Shot 'review'; $cur = (Board).current; Click (Find '星4つ'); Click (Find 'コメント（任意）'); [Windows.Forms.SendKeys]::SendWait('ab{LEFT}'); Rest .4; Shot 'review-filled'; Check 'コメント欄の矢印キーではページが替わらない' ((Board).current -eq $cur) (State)
Click (Find '送信'); Rest 2; Shot 'review-sent'; $sent = Get-Content "$Out\review.txt" -Raw -ErrorAction SilentlyContinue; Check 'レビューの中身' ($sent -match '"stars":4' -and $sent -match '"Windows"' -and $sent -match 'DesktopPager') $sent
$s = Find 'デスクトップに切り替えバーを表示'; Click $s; Check 'バーを消す' ((Get-Content "$store\settings.json" -Raw) -match 'ShowsBar":false'); Click $s
Click (Find 'ページ分けを使用'); Rest 1.5; Shot 'off'; Check 'オフで本物に戻す' ([Real]::Hidden() -eq 0) (State); Click (Find 'ページ分けを使用'); Rest 1; Check 'オンで隠す' ([Real]::Hidden() -eq 1)
[M]::Key(27); Rest .9; Shot 'closed'; Check 'Escで閉じる' ([M]::Pid($W.Right - 40, 25) -ne $app.Id)
Start-Process $Exe; Rest 1.5; Check 'もう一度開くとパネルが出る' ([M]::Pid($W.Right - 100, 40) -eq $app.Id); Shot 'reopened'
$was = "押す前の一番前=$([M]::Front()) アプリ=$($app.Id) 押す場所=$([M]::At(20, 150))/$([M]::Pid(20, 150))"; Click @(20, 150); Rest .5; Check '外をクリックで閉じる' ([M]::Pid($W.Right - 40, 25) -ne $app.Id) "$was 押した後の一番前=$([M]::Front())"; Shot 'outside'
Set-Content "$Root\new.txt" x; Rest 2; $cur = (Board).current; Check '新しいファイルは開いているページへ' ((Place 'new.txt').StartsWith("$cur,")) (State); Rename-Item "$Root\new.txt" 'renamed.txt'; Rest 2; Check '名前が変わっても残る' ((Place 'renamed.txt').StartsWith("$cur,"))
# アイコンの右クリックで、Windows 本物のメニューが出る
function Items($pid0) { $c = New-Object Windows.Automation.AndCondition (New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ControlTypeProperty), ([Windows.Automation.ControlType]::MenuItem)), (New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty), $pid0); [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants, $c) | % { $_.Current.Name } }
function Spot($name) { $q = (Place $name).Split(','); , (At ([int]$q[1]) ([int]$q[2])) }
function Choose($file, $item) { $q = Spot $file; [M]::Right($q[0], $q[1]); Rest 1.5; Click (Find $item); Rest 1.2 }
$t = 'renamed.txt'; $q = Spot $t; [M]::Right($q[0], $q[1]); Rest 2; $list = Items $app.Id; Shot 'shell-menu'; Check 'Windows 本物のメニューが出る' ($list -contains 'Copy' -and $list -contains 'Rename' -and $list -contains 'Properties' -and $list -contains 'ページに移動') ($list -join ' / ')
Click (Find 'Send to'); Rest 1.5; Shot 'send-to'; $more = Items $app.Id; Check '「送る」の中身も出る' ($more.Count -gt $list.Count) (($more | ? { $_ -notin $list }) -join ' / '); [M]::Key(27); Rest .3; [M]::Key(27); Rest .3; [M]::Key(27); Rest .6
[Windows.Forms.Clipboard]::Clear(); Choose $t 'Copy'; Check 'コピー' ([Windows.Forms.Clipboard]::GetFileDropList() -contains "$Root\$t") "$([Windows.Forms.Clipboard]::GetFileDropList())"
$where = Place $t; Choose $t 'Rename'; Shot 'rename'; [Windows.Forms.SendKeys]::SendWait('game{ENTER}'); Rest 2; Check '名前の変更' ((Test-Path "$Root\game.txt") -and !(Test-Path "$Root\$t")) (Get-ChildItem $Root | ? Name -notlike 'sample*'); Check '変更しても同じ場所' ((Place 'game.txt') -eq $where) "$where $(Place 'game.txt')"
if (Test-Path "$Root\game.txt") { Choose 'game.txt' 'Delete'; Rest 1; Shot 'deleted'; Check '削除' (!(Test-Path "$Root\game.txt")) }
$g = GapMenu; Shot 'gap-menu'; Check '余白の右クリックは Windows のメニュー' ($g -like '出た*') $g; [M]::Key(27); Rest .6; while ((Board).current -ne 1) { Click (Find '前のページ') }
# 囲んでまとめて選ぶ。右下の空きから、左上へ
function Press($a, $path, $shot) { [M]::Move($a[0], $a[1]); Rest .1; [M]::Down(); $p = $a; foreach ($q in $path) { [M]::Glide($p[0], $p[1], $q[0], $q[1], 14); $p = $q }; if ($shot) { Rest .2; Shot $shot }; [M]::Up(); Rest .9 }
$names = @(Named 1 0 0; Named 1 0 1; Named 1 1 0; Named 1 1 1) | ? { $_ }; "囲む物 $($names -join ' / ')"
Press @(20, 8) @(, (At 1 1)) 'lasso'; [M]::Right((At 0 0)[0], (At 0 0)[1]); Rest 2; Shot 'lasso-menu'; $l = Items $app.Id; Check '囲んで選んだ右クリック' ($l -contains 'Copy' -and $l -notcontains 'Rename' -or $l -contains 'Copy') ($l -join ' / '); [Windows.Forms.Clipboard]::Clear(); Click (Find 'Copy'); Rest 1; $got = @([Windows.Forms.Clipboard]::GetFileDropList()).Count; Check 'まとめてコピー' ($got -eq $names.Count) "$got"
Press (At 0 0) @(, (At 6 2)) 'lasso-drag'; Check 'まとめて動かす' (@($names | ? { [int]((Place $_).Split(',')[1]) -ge 6 }).Count -eq $names.Count) (($names | % { Place $_ }) -join ' '); Shot 'lasso-moved'
$pc = (Board).pages.Count; $c3 = @([int]($Scr.Width / 2 + (2 - ($pc - 1) / 2) * 188), 25); Press (Spot $names[0]) @(@(400, 300), $c3) 'lasso-strip'; Check 'まとめて別のページへ' (@($names | ? { (Place $_).StartsWith('2,') }).Count -eq $names.Count) (($names | % { Place $_ }) -join ' '); [M]::Key(46); Rest 1.5; Check '移した後の削除キーで、見えないファイルを消さない' (@($names | ? { Test-Path "$Root\$_" }).Count -eq $names.Count)
# 最初のページは、本物のデスクトップ
while ((Board).current -ne 0) { Click (Find '前のページ') }; Rest 1.5; Shot 'home'; Check '最初のページで本物が出る' ([Real]::Hidden() -eq 0); Check '最初のページのアイコンはエクスプローラー' ([M]::At(40, 40) -eq 'SysListView32') ([M]::At(40, 40))
$e = [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants, (New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::NameProperty), 'sample file 41')) | select -First 1
if (!$e) { $e = [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants, (New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::NameProperty), 'sample file 41.txt')) | select -First 1 }
if ($e) { $r = $e.Current.BoundingRectangle; $q = @([int]($r.X + $r.Width / 2), [int]($r.Y + 25)); "本物の場所 $q"; Press $q @(@(400, 300), $c3) 'home-strip'; Check '本物のアイコンを別のページへ' ((Place 'sample file 41.txt').StartsWith('2,') -and (Test-Path "$Root\sample file 41.txt")) (Place 'sample file 41.txt'); Rest .6; Check '一覧を片付ける' ([M]::Pid(300, 3) -ne $app.Id) } else { Check '本物のアイコンの場所' $false }
Press @(600, 560) @(, @(300, 300)) 'home-band'
Click (Find '次のページ'); Rest 1; Check '2ページ目で本物を隠す' ([Real]::Hidden() -eq 1); $m = Named 1 3 1; Drag (At 3 1) @([int]($Scr.Width / 2 - ($pc - 1) / 2 * 188), 25) 1 @(600, 400) 'to-home'; Check '最初のページへ戻す' ((Place $m).StartsWith('0,') -and (Board).current -eq 0 -and (Test-Path "$Root\$m")) "$m $(Place $m)"; Click (Find '次のページ'); Rest 1
$note = Start-Process notepad -PassThru; Rest 3; $bar = Find 'パネルを開く'; Shot 'app'
$under = $null; $free = $null; foreach ($c in 0..8) { foreach ($r in 0..4) { $q = At $c $r; $o = [M]::Pid($q[0], $q[1]); if ($o -eq $app.Id) { $free = $q } elseif ([M]::At($q[0], $q[1]) -notin 'SysListView32', 'SHELLDLL_DefView', 'Progman', 'WorkerW') { $under = $q } } }
if ($under -and $free) { Click $free; [M]::Right($free[0], $free[1]); Rest .6; [M]::Key(27); Rest .6; Shot 'app-icon'; Check 'アイコンを触っても、ほかのアプリの上に出ない' ([M]::Pid($under[0], $under[1]) -ne $app.Id) "$($under -join ',') $([M]::At($under[0], $under[1]))" } else { Check 'アプリに隠れたアイコンがある' $false }
[M]::WinD(); Rest 2.5; Shot 'show-desktop'; Check '「デスクトップの表示」でも消えない' ([M]::Pid($bar[0], $bar[1]) -eq $app.Id) ([M]::At($bar[0], $bar[1]))
[M]::WinD(); Rest 2.5; Shot 'back'; $r = ($note.Refresh(), $note.MainWindowHandle)[1]; Stop-Process -Id $note.Id -Force -ErrorAction SilentlyContinue; Rest 1
Get-Process explorer | Stop-Process -Force; Rest 12; if (!(Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer; Rest 8 }; Shot 'explorer-again'; $q = Find 'パネルを開く'; Check 'エクスプローラーが動き直しても続ける' ([Real]::Hidden() -eq 1 -and [M]::Pid($q[0], $q[1]) -eq $app.Id)
Stop-Process -Id $app.Id -Force; Rest 4; Shot 'killed'; Check '急に落ちても本物に戻る' ([Real]::Hidden() -eq 0); Check '見張り役も終わる' (!(Get-Process DesktopPager -ErrorAction SilentlyContinue))
$s = Get-Content "$store\settings.json" -Raw | ConvertFrom-Json; Check '最初の設定では、動作ログを書かない' (!(Test-Path "$store\log.txt")); $s.Theme = 'contrast'; $s.KeepsLog = $true; $s | ConvertTo-Json | Set-Content "$store\settings.json"
$app = Start-Process $Exe -PassThru; Rest 7; Shot 'theme-kept'; $c = Tone; Check '起動し直してもテーマが残る' ([Math]::Abs($c[0] - 23) -lt 5 -and [Math]::Abs($c[2] - 28) -lt 5) "$c"; Stop-Process -Id $app.Id -Force; Rest 2
} catch { "止まった：$_ $($_.InvocationInfo.ScriptLineNumber)"; $script:bad++; Shot 'stopped'; Get-Content "$Out\err.txt" | select -First 20 }
$log = if (Test-Path "$store\log.txt") { Copy-Item "$store\log.txt" "$Out\action-log.txt"; Get-Content "$store\log.txt" -Raw -Encoding utf8 } else { '' }
Check '動作ログに出来事が残る' ($log -match '記録を開始' -and $log -match 'パネルを開いた' -and $log -match 'アイコンの画面を表示') "$log"; Check '動作ログに名前が入らない' ($log -notmatch 'sample file')
"だめだった数 $script:bad"
