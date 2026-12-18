# win-macnifier shared window helpers: dark theme, translucent backdrop, rounded corners, no native caption
# buttons. Dot-source this file, then call Import-MacTheme and Enable-GlassWindow. Original work, MIT license.

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

if (-not ('WinMacnifier.Dwm' -as [type])) {
    Add-Type -Namespace WinMacnifier -Name Dwm -MemberDefinition @'
[System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
public struct Margins { public int Left; public int Right; public int Top; public int Bottom; }

[System.Runtime.InteropServices.DllImport("dwmapi.dll")]
public static extern int DwmSetWindowAttribute(System.IntPtr hwnd, int attribute, ref int value, int size);

[System.Runtime.InteropServices.DllImport("dwmapi.dll")]
public static extern int DwmExtendFrameIntoClientArea(System.IntPtr hwnd, ref Margins margins);

[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetForegroundWindow(System.IntPtr hwnd);

[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern void keybd_event(byte vk, byte scan, int flags, System.UIntPtr extra);

[System.Runtime.InteropServices.DllImport("shell32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);

[System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
public static extern int GetWindowLong(System.IntPtr hwnd, int index);

[System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
public static extern int SetWindowLong(System.IntPtr hwnd, int index, int value);
'@
}

$script:UiDir = $PSScriptRoot

# Give this process its own taskbar identity, so the taskbar shows the win-macnifier icon instead of grouping the
# window under Windows PowerShell. Must run before any window is created.
[void][WinMacnifier.Dwm]::SetCurrentProcessExplicitAppUserModelID('WinMacnifier.App')

# Loads a XAML file (window or resource dictionary).
function Import-Xaml([string]$path) {
    $text = [System.IO.File]::ReadAllText($path)
    return [System.Windows.Markup.XamlReader]::Parse($text)
}

# Merges the shared theme into a window's resources.
function Import-MacTheme($window) {
    $theme = Import-Xaml (Join-Path $script:UiDir 'Theme.xaml')
    $window.Resources.MergedDictionaries.Add($theme)
    return $theme
}

# Call before the window is shown. Turns on dark mode, the acrylic backdrop (Windows 11 22H2 or newer) and
# rounded corners, and removes the native caption buttons (the window draws its own traffic lights).
# Falls back to a solid dark background where the backdrop is not available.
function Enable-GlassWindow($window, [string]$fallbackColor = '#FF1C1C1F') {
    $handler = {
        param($sender, $e)
        $helper = New-Object System.Windows.Interop.WindowInteropHelper($sender)
        $hwnd = $helper.Handle

        $GWL_STYLE = -16
        $WS_SYSMENU = 0x00080000
        $style = [WinMacnifier.Dwm]::GetWindowLong($hwnd, $GWL_STYLE)
        [void][WinMacnifier.Dwm]::SetWindowLong($hwnd, $GWL_STYLE, ($style -band (-bnot $WS_SYSMENU)))

        $on = 1
        [void][WinMacnifier.Dwm]::DwmSetWindowAttribute($hwnd, 20, [ref]$on, 4)        # immersive dark mode
        $round = 2
        [void][WinMacnifier.Dwm]::DwmSetWindowAttribute($hwnd, 33, [ref]$round, 4)     # rounded corners

        $acrylic = 3
        $ok = $false
        if ([Environment]::OSVersion.Version.Build -ge 22621) {
            $ok = ([WinMacnifier.Dwm]::DwmSetWindowAttribute($hwnd, 38, [ref]$acrylic, 4) -eq 0)
        }
        if ($ok) {
            $source = [System.Windows.Interop.HwndSource]::FromHwnd($hwnd)
            $source.CompositionTarget.BackgroundColor = [System.Windows.Media.Colors]::Transparent
            $m = New-Object WinMacnifier.Dwm+Margins
            $m.Left = -1; $m.Right = -1; $m.Top = -1; $m.Bottom = -1
            [void][WinMacnifier.Dwm]::DwmExtendFrameIntoClientArea($hwnd, [ref]$m)
            $sender.Background = [System.Windows.Media.Brushes]::Transparent
        } else {
            $sender.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString($fallbackColor)
        }
    }.GetNewClosure()
    $window.Add_SourceInitialized($handler)
    # The installer starts from a hidden PowerShell, so Windows often leaves the new window in the background,
    # and the acrylic backdrop then turns flat grey. Bring the window to the front once it has been drawn.
    $window.Add_ContentRendered({
        param($sender, $e)
        $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($sender)).Handle
        # A tap on Alt lets this process take the foreground when it was started in the background.
        [WinMacnifier.Dwm]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
        [WinMacnifier.Dwm]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
        [void][WinMacnifier.Dwm]::SetForegroundWindow($hwnd)
        [void]$sender.Activate()
    })
}

# Sets the app icon on the window (taskbar, Alt+Tab) and, if given, on an Image element.
function Set-AppIcon($window, $image) {
    $root = Join-Path $script:UiDir '..\assets'
    $ico = Join-Path $root 'icon.ico'
    $png = Join-Path $root 'icon-256.png'
    if (Test-Path $ico) { $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.Uri((Resolve-Path $ico).Path))) }
    if ($image -and (Test-Path $png)) {
        $image.Source = New-Object System.Windows.Media.Imaging.BitmapImage((New-Object System.Uri((Resolve-Path $png).Path)))
    }
}

# Processes pending UI work so the window stays responsive during a long loop.
function Invoke-UiEvents {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $callback = [System.Windows.Threading.DispatcherOperationCallback] {
        param($f)
        $f.Continue = $false
        return $null
    }
    [void][System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke(
        [System.Windows.Threading.DispatcherPriority]::Background, $callback, $frame)
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

# Shows a win-macnifier dialog (ui/Dialog.xaml, laid out like a macOS alert) and waits for an answer. Use it for
# every confirmation, notice and error instead of the standard Windows message box.
#   -Owner        window to center on and stay above (optional)
#   -Heading      bold first line; -Message the text under it
#   -Primary      the main button (Enter); -Secondary the other one (Esc), leave empty for a single button
#   -Destructive  shows the main button in red, for actions that remove something
#   -CheckText    adds a checkbox with this text; -Checked is its first state
#   -ScreenshotPath  saves a picture of the dialog (over its owner) and closes it: used by CI to review the look
# Returns an object with Button ('Primary', 'Secondary' or 'Closed') and Checked.
function Show-MacDialog {
    param($Owner = $null, [string]$Heading = '', [string]$Message = '', [string]$Primary = 'OK',
          [string]$Secondary = '', [switch]$Destructive, [string]$CheckText = '', [bool]$Checked = $true,
          [string]$ScreenshotPath = '')
    $dialog = Import-Xaml (Join-Path $script:UiDir 'Dialog.xaml')
    [void](Import-MacTheme $dialog)
    Enable-GlassWindow $dialog
    Set-AppIcon $dialog $dialog.FindName('Icon')
    $dialog.Title = $(if ($Heading) { $Heading } else { 'win-macnifier' })

    # (PowerShell names are not case-sensitive: these must not reuse the parameter names.)
    $headingBlock = $dialog.FindName('Heading'); $messageBlock = $dialog.FindName('Message')
    $headingBlock.Text = $Heading
    if (-not $Heading) { $headingBlock.Visibility = 'Collapsed'; $messageBlock.Margin = New-Object System.Windows.Thickness(0, 14, 0, 0) }
    $messageBlock.Text = $Message
    if (-not $Message) { $messageBlock.Visibility = 'Collapsed' }

    $check = $dialog.FindName('Check')
    if ($CheckText) {
        $dialog.FindName('CheckRow').Visibility = 'Visible'
        $dialog.FindName('CheckText').Text = $CheckText
        $check.IsChecked = $Checked
        # The whole row toggles the checkbox, like a label.
        $dialog.FindName('CheckRow').Add_PreviewMouseLeftButtonDown({
            param($s, $e)
            $check.IsChecked = -not $check.IsChecked
            $e.Handled = $true
        }.GetNewClosure())
    }

    $result = [pscustomobject]@{ Button = 'Closed'; Checked = $false }
    $btnPrimary = $dialog.FindName('BtnPrimary'); $btnSecondary = $dialog.FindName('BtnSecondary')
    $btnPrimary.Content = $Primary
    if ($Destructive) { $btnPrimary.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#FFFF453A') }
    if ($Secondary) {
        $btnSecondary.Content = $Secondary
    } else {
        $btnSecondary.Visibility = 'Collapsed'
        $btnSecondary.IsCancel = $false
        [System.Windows.Controls.Grid]::SetColumn($btnPrimary, 0)
        [System.Windows.Controls.Grid]::SetColumnSpan($btnPrimary, 2)
        $btnPrimary.Margin = New-Object System.Windows.Thickness(0)
        $btnPrimary.IsCancel = $true
    }
    $btnPrimary.Add_Click({ $result.Button = 'Primary'; $dialog.Close() }.GetNewClosure())
    $btnSecondary.Add_Click({ $result.Button = 'Secondary'; $dialog.Close() }.GetNewClosure())

    # No title bar: drag the dialog by its background.
    $dialog.FindName('Root').Add_MouseLeftButtonDown({ try { $dialog.DragMove() } catch { } }.GetNewClosure())

    $ownerOk = $false
    if ($Owner) { try { $dialog.Owner = $Owner; $ownerOk = $true } catch { } }
    if (-not $ownerOk) { $dialog.WindowStartupLocation = 'CenterScreen'; $dialog.ShowInTaskbar = $true }

    if ($ScreenshotPath) {
        $shotTarget = $(if ($ownerOk) { $Owner } else { $dialog })
        # A closure does not see script functions, so it gets this one as a script block.
        $saveShot = ${function:Save-WindowScreenshot}
        $timer = New-Object System.Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromSeconds(1.5)
        $timer.Add_Tick({ $timer.Stop(); & $saveShot $shotTarget $ScreenshotPath; $dialog.Close() }.GetNewClosure())
        $dialog.Add_ContentRendered({ $timer.Start() }.GetNewClosure())
    }

    [void]$dialog.ShowDialog()
    $result.Checked = [bool]$check.IsChecked
    return $result
}

# Saves a picture of the window as it appears on screen (backdrop included). Used by CI to review the look.
function Save-WindowScreenshot($window, [string]$path) {
    Add-Type -AssemblyName System.Drawing
    $source = [System.Windows.PresentationSource]::FromVisual($window)
    $scale = 1.0
    if ($source) { $scale = $source.CompositionTarget.TransformToDevice.M11 }
    $x = [int]($window.Left * $scale); $y = [int]($window.Top * $scale)
    $w = [int]($window.ActualWidth * $scale); $h = [int]($window.ActualHeight * $scale)
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($x, $y, 0, 0, (New-Object System.Drawing.Size($w, $h)))
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}
