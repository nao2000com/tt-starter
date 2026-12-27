# Launcher window that manages projects in WSL and opens them in a Dev Container.
param([string]$Distro)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$env:WSL_UTF8 = '1'
$appTitle = 'Tokotachi ランチャー'
$templateRepo = 'nao2000com/tt-starter'
$scriptDir = $PSScriptRoot
# build-launcher.sh replaces the next line with the files that the single-file launcher needs.
$embeddedFiles = @{}
if ($embeddedFiles.Count) {
    $scriptDir = Join-Path ([IO.Path]::GetTempPath()) 'tokotachi-launcher'
    [void](New-Item -ItemType Directory -Force $scriptDir)
    foreach ($name in $embeddedFiles.Keys) {
        [IO.File]::WriteAllText((Join-Path $scriptDir $name), $embeddedFiles[$name].Replace("`r`n", "`n") + "`n")
    }
}
$version = [IO.File]::ReadAllText((Join-Path $scriptDir 'version.txt')).Trim()

# Hands the certificates that were added to this PC, for example by a company, to the containers.
# Public ones are left out because the containers have their own list.
function Update-Certificates {
    $public = @(Get-ChildItem Cert:\LocalMachine\AuthRoot | ForEach-Object Thumbprint)
    $added = @(Get-ChildItem Cert:\LocalMachine\Root, Cert:\CurrentUser\Root | Sort-Object Thumbprint -Unique | Where-Object {
        $usages = @($_.EnhancedKeyUsageList | ForEach-Object ObjectId)
        $_.Thumbprint -notin $public -and $_.NotAfter -gt (Get-Date) -and
        $_.Subject -notmatch 'Microsoft|VeriSign|Symantec|COMODO|DigiCert|Thawte|Code (Signing|Verification)|CN=localhost' -and
        (-not $usages -or '1.3.6.1.5.5.7.3.1' -in $usages)
    })
    $text = -join ($added | ForEach-Object {
        "-----BEGIN CERTIFICATE-----`n" + ([Convert]::ToBase64String($_.RawData, 'InsertLineBreaks') -replace "`r", '') + "`n-----END CERTIFICATE-----`n"
    })
    $file = Join-Path $scriptDir 'windows-ca.crt'
    if ($text) { [IO.File]::WriteAllText($file, $text) } elseif (Test-Path $file) { Remove-Item $file }
}
Update-Certificates
$script:items = @(); $script:merged = @(); $script:srcDir = ''; $script:gitlab = ''; $script:busy = $false

function New-Control($type, $parent, $x, $y, $w, $h, $text = '') {
    $c = New-Object "Windows.Forms.$type"
    $c.SetBounds($x, $y, $w, $h); $c.Text = $text
    $parent.Controls.Add($c); $c
}

$form = New-Object Windows.Forms.Form
$form.Text = "$appTitle $version"; $form.ClientSize = '640,500'; $form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false
$form.Font = New-Object Drawing.Font('Yu Gothic UI', 10)

[void](New-Control Label $form 16 12 290 22 'プロジェクト')
[void](New-Control Label $form 334 12 290 22 'ブランチ（ダブルクリックで開く）')
$projectList = New-Control ListBox $form 16 36 290 200
$branchList = New-Control ListBox $form 334 36 290 200
$addProject = New-Control Button $form 16 244 66 32 '追加...'
$deleteProject = New-Control Button $form 88 244 142 32 'プロジェクトを削除'
$openWeb = New-Control Button $form 236 244 70 32 'GitHub'
$addBranch = New-Control Button $form 334 244 142 32 '追加...'
$deleteBranch = New-Control Button $form 482 244 142 32 'ブランチを削除'
$open = New-Control Button $form 16 292 290 44 'VS Code で開く'
$aiList = New-Control ComboBox $form 314 300 142 30
$aiList.DropDownStyle = 'DropDownList'
$aiList.Items.AddRange(@('AI は開かない', 'Claude Code', 'GitHub Copilot'))
$updateProject = New-Control Button $form 464 292 160 44 '開発環境を更新'
$open.Font = New-Object Drawing.Font('Yu Gothic UI', 12, [Drawing.FontStyle]::Bold)
$log = New-Control TextBox $form 16 350 608 90
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Vertical'
$progress = New-Control ProgressBar $form 16 456 134 22
$progress.Style = 'Marquee'; $progress.Visible = $false
$setup = New-Control Button $form 160 450 168 32 'セットアップ確認'
$shortcut = New-Control Button $form 334 450 186 32 'デスクトップに置く'
$refresh = New-Control Button $form 526 450 98 32 '再読み込み'

$newVersion = New-Control LinkLabel $form 16 492 608 24
$newVersion.Visible = $false

function Show-Message($text, $icon = 'Information') {
    [void][Windows.Forms.MessageBox]::Show($form, $text, $appTitle, 'OK', $icon)
}
function Confirm-Action($text) {
    [Windows.Forms.MessageBox]::Show($form, $text, $appTitle, 'YesNo', 'Question') -eq 'Yes'
}
function Show-InputDialog($title, $message, [string[]]$labels, $value = '', $choiceLabel = '', [string[]]$choices = @()) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = $title; $dialog.Font = $form.Font; $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'; $dialog.MaximizeBox = $false; $dialog.MinimizeBox = $false
    $height = 24 + 22 * @($message -split "`n").Count
    [void](New-Control Label $dialog 16 12 428 $height $message)
    $y = $height + 16
    # The chosen item is returned after the texts.
    if ($choices) {
        [void](New-Control Label $dialog 16 $y 428 22 $choiceLabel)
        $list = New-Control ComboBox $dialog 16 ($y + 24) 428 28
        $list.DropDownStyle = 'DropDownList'; $list.Items.AddRange($choices); $list.SelectedIndex = 0
        $y += 62
    }
    $boxes = foreach ($label in $labels) {
        [void](New-Control Label $dialog 16 $y 428 22 $label)
        New-Control TextBox $dialog 16 ($y + 24) 428 28
        $y += 62
    }
    @($boxes)[0].Text = $value
    $ok = New-Control Button $dialog 254 ($y + 4) 90 32 'OK'; $ok.DialogResult = 'OK'
    $cancel = New-Control Button $dialog 354 ($y + 4) 90 32 'キャンセル'; $cancel.DialogResult = 'Cancel'
    $dialog.AcceptButton = $ok; $dialog.CancelButton = $cancel
    $dialog.ClientSize = New-Object Drawing.Size(460, ($y + 50))
    $result = $dialog.ShowDialog($form)
    $values = @($boxes | ForEach-Object { $_.Text.Trim() })
    if ($choices) { $values += $list.SelectedItem }
    $dialog.Dispose()
    if ($result -eq 'OK') { , $values }
}

function Set-Busy([bool]$busy) {
    $script:busy = $busy
    $progress.Visible = $busy
    foreach ($c in $projectList, $branchList, $addProject, $setup, $shortcut, $refresh) { $c.Enabled = -not $busy }
    Update-Buttons
}
function Update-Buttons {
    $hasProject = -not $script:busy -and $null -ne $projectList.SelectedItem
    $hasBranch = $hasProject -and $null -ne $branchList.SelectedItem
    foreach ($c in $deleteProject, $openWeb, $addBranch, $updateProject) { $c.Enabled = $hasProject }
    foreach ($c in $deleteBranch, $open) { $c.Enabled = $hasBranch }
    $openWeb.Text = Get-Service $projectList.SelectedItem
}

# Reads the registry because wsl.exe may offer an installation when WSL is missing.
function Get-Distro {
    $all = @(Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object { $_.State -eq 1 -and $_.DistributionName })
    if ($Distro) { return $all | Where-Object DistributionName -eq $Distro | Select-Object -First 1 }
    $all | Where-Object DistributionName -like 'Ubuntu*' |
        Sort-Object @{ Expression = { $_.DistributionName -ne 'Ubuntu' } }, @{ Expression = 'DistributionName'; Descending = $true } |
        Select-Object -First 1
}

# Runs a console program without freezing the window. Returns the exit code and output lines.
function Invoke-Hidden($file, $arguments, [switch]$Quiet) {
    Set-Busy $true
    try {
        $info = New-Object Diagnostics.ProcessStartInfo $file
        $info.Arguments = $arguments
        $info.UseShellExecute = $false; $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true
        $info.StandardOutputEncoding = [Text.Encoding]::UTF8
        $process = [Diagnostics.Process]::Start($info)
        $process.StandardInput.Close()
        $lines = New-Object Collections.Generic.List[string]
        $read = $process.StandardOutput.ReadLineAsync()
        while ($true) {
            if (-not $read.IsCompleted) {
                [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30; continue
            }
            if ($null -eq $read.Result) { break }
            $lines.Add($read.Result)
            # Lines such as "owner=name" are data for this window, not messages for the user.
            if (-not $Quiet -and $read.Result -cnotmatch '^[a-z]+=') { $log.AppendText($read.Result + "`r`n") }
            $read = $process.StandardOutput.ReadLineAsync()
        }
        $process.WaitForExit()
        [pscustomobject]@{ Code = $process.ExitCode; Lines = $lines.ToArray() }
    } finally { Set-Busy $false }
}
function Invoke-Backend([string[]]$arguments, [switch]$Quiet) {
    $found = Get-Distro
    if (-not $found) {
        return [pscustomobject]@{ Code = 127; Lines = @('WSL の Ubuntu が見つかりません。「セットアップ確認」を開いてください。') }
    }
    $script:distroName = $found.DistributionName
    Invoke-Hidden 'wsl.exe' "-d $script:distroName --cd `"$scriptDir`" -- bash -c `"exec bash ./manage-projects.sh $($arguments -join ' ') 2>&1`"" -Quiet:$Quiet
}
# Runs a program in its own visible window and waits for it without freezing this window.
function Invoke-Visible($file, $arguments) {
    Set-Busy $true
    try {
        $process = Start-Process $file -ArgumentList $arguments -PassThru
        while (-not $process.HasExited) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
    } finally { Set-Busy $false }
}
function Start-GitHubLogin {
    Show-Message "次に開く黒い画面のコードを https://github.com/login/device に入力してください。`n初回は、コードが出るまで数分かかることがあります。"
    Invoke-Visible 'wsl.exe' "-d $script:distroName --cd `"$scriptDir`" -- bash ./manage-projects.sh login"
}
# Asks for the GitLab of this PC and an access token. Running it again also checks the
# certificate again, so a decision to ignore errors can be taken back.
function Start-GitLabLogin {
    $v = Show-InputDialog 'GitLab の設定' "使う GitLab の URL を入力してください。`nこの PC だけに保存します。" 'URL（例: https://gitlab.example.com）' $script:gitlab
    if (-not $v) { return }
    $url = $v[0].TrimEnd('/')
    if ($url -notmatch '^https?://[A-Za-z0-9.-]+(:\d+)?$') {
        Show-Message "使えない URL です: $url`n`nhttps:// から始まる、サーバーの場所だけを入力してください。" 'Warning'; return
    }
    $result = Invoke-Backend @('set-gitlab', $url)
    if ($result.Code -eq 11) {
        $text = "$url の証明書を確認できませんでした。`nWindows に入っている会社の証明書も使いましたが、一致しません。`n`n" +
            "【注意】エラーを無視すると、通信の途中で別のサーバーになりすまされても気づけず、トークンやコードを盗まれるおそれがあります。" +
            "社内ネットワークなど、信頼できる場所だけで使ってください。`n`n" +
            "無視するのは、この PC の、この GitLab との通信だけです。「セットアップ確認」の GitLab の設定をやり直すと、元に戻せます。`n`n証明書のエラーを無視しますか？"
        if ([Windows.Forms.MessageBox]::Show($form, $text, $appTitle, 'YesNo', 'Warning', 'Button2') -ne 'Yes') { return }
        $result = Invoke-Backend @('set-gitlab', $url, 'insecure')
    }
    if ($result.Code -ne 0) { Show-Message ("GitLab を設定できませんでした。`n`n" + (($result.Lines | Select-Object -Last 6) -join "`n")) 'Error'; return }
    $script:gitlab = $url
    $user = Get-Value $result 'user'
    if ($user -and -not (Confirm-Action "$user でログイン済みです。別のトークンでログインし直しますか？")) { return }
    Show-Message ("アクセストークンを作るページを開きます。`n`n1. 有効期限を決めて、トークンを作ります（権限は api と write_repository）。`n2. 表示されたトークンをコピーします。`n" +
        "3. 黒い画面に貼り付けて、Enter を押します。`n`nトークンはパスワードと同じです。チャットやファイルに書かないでください。")
    Start-Process "$url/-/user_settings/personal_access_tokens?name=tokotachi-launcher&scopes=api,write_repository"
    Invoke-Visible 'wsl.exe' "-d $script:distroName --cd `"$scriptDir`" -- bash ./manage-projects.sh login-gitlab"
}
# Same as Invoke-Backend, but asks for a login when needed and reports failures.
function Invoke-Action([string[]]$arguments) {
    $result = Invoke-Backend $arguments
    if ($result.Code -in 10, 12) {
        if ($result.Code -eq 10) { Start-GitHubLogin } else { Start-GitLabLogin }
        $result = Invoke-Backend $arguments
    }
    if ($result.Code -ne 0) {
        Show-Message ("処理に失敗しました。`n`n" + (($result.Lines | Select-Object -Last 6) -join "`n")) 'Error'
        return $null
    }
    $result
}
function Get-Value($result, $key) {
    ($result.Lines | Where-Object { $_ -like "$key=*" } | Select-Object -First 1) -replace "^$key=", ''
}

function Get-Service($project) {
    $url = "$(($script:items | Where-Object { $_.Kind -eq 'project' -and $_.Project -eq $project }).Value)"
    if ($script:gitlab -and $url.StartsWith("$script:gitlab/")) { 'GitLab' } else { 'GitHub' }
}
function Update-List($project, $branch) {
    if (-not $project) { $project = $projectList.SelectedItem }
    $result = Invoke-Backend @('list') -Quiet
    if ($result.Code -ne 0) { Show-Message ("一覧を取得できませんでした。`n`n" + ($result.Lines -join "`n")) 'Error'; return }
    $script:items = @($result.Lines | ForEach-Object {
        $f = $_ -split "`t"; [pscustomobject]@{ Kind = $f[0]; Project = $f[1]; Value = $f[2] }
    })
    $script:srcDir = ($script:items | Where-Object Kind -eq 'src').Project
    $script:gitlab = "$(($script:items | Where-Object Kind -eq 'gitlab').Project)"
    $existing = @($script:items | Where-Object Kind -eq 'branch' | ForEach-Object { "$($_.Project)/$($_.Value)" })
    $script:merged = @($script:merged | Where-Object { $_ -in $existing })
    $projectList.Items.Clear(); $branchList.Items.Clear()
    foreach ($i in $script:items | Where-Object Kind -eq 'project') { [void]$projectList.Items.Add($i.Project) }
    if ($project -and $projectList.Items.Contains($project)) { $projectList.SelectedItem = $project }
    elseif ($projectList.Items.Count) { $projectList.SelectedIndex = 0 }
    if ($branch -and $branchList.Items.Contains($branch)) { $branchList.SelectedItem = $branch }
    Update-Buttons
}
function Update-Branches($branch) {
    $branchList.Items.Clear()
    foreach ($i in $script:items | Where-Object { $_.Kind -eq 'branch' -and $_.Project -eq $projectList.SelectedItem }) {
        [void]$branchList.Items.Add($i.Value)
    }
    if ($branch -and $branchList.Items.Contains($branch)) { $branchList.SelectedItem = $branch }
    elseif ($branchList.Items.Count) { $branchList.SelectedIndex = 0 }
    Update-Buttons
}

# Offers to delete the branches whose pull request is merged. Declined ones stay marked in the list,
# and so do those with knowledge notes that would be lost.
function Remove-MergedBranches {
    $log.AppendText("マージ済みのブランチを調べています...`r`n")
    $found = @((Invoke-Backend @('merged') -Quiet).Lines | Where-Object { $_ -match "^(merged|kept)`t" } | ForEach-Object {
        $f = $_ -split "`t"; [pscustomobject]@{ Kept = $f[0] -eq 'kept'; Project = $f[1]; Branch = $f[2]; Ignored = @($f[3] -split '\|' | Where-Object { $_ }) }
    })
    $script:merged = @($found | ForEach-Object { "$($_.Project)/$($_.Branch)" })
    foreach ($m in $found | Where-Object Kept) {
        $log.AppendText("未整理の知識メモなどがあるため、片付けずに残します: $($m.Project) / $($m.Branch)`r`n")
    }
    if ($found) { Update-Branches $branchList.SelectedItem }
    $found = @($found | Where-Object { -not $_.Kept })
    if (-not $found) { $log.AppendText("片付けるブランチは見つかりませんでした。`r`n"); return }
    $text = "マージ済みのブランチが $($found.Count) つあります。PC から片付けますか？`n"
    foreach ($m in $found | Select-Object -First 10) {
        $text += "`n・$($m.Project) / $($m.Branch)"
        if ($m.Ignored) {
            $text += "`n　　一緒に消える、git の対象外のもの: " + (($m.Ignored | Select-Object -First 5) -join '、')
            if ($m.Ignored.Count -gt 5) { $text += " ほか $($m.Ignored.Count - 5) 件" }
        }
    }
    if ($found.Count -gt 10) { $text += "`n・ほか $($found.Count - 10) つ" }
    $text += "`n`n内容は main に入っています。GitHub や GitLab 側は変わりません。`n先に、これらを開いている VS Code を閉じてください。"
    if (-not (Confirm-Action $text)) { return }
    foreach ($m in $found) { [void](Invoke-Action @('delete-merged', $m.Project, $m.Branch)) }
    Update-List
}

function Test-Name($name, [switch]$Branch) {
    $segment = '[a-z0-9][a-z0-9._-]*'
    $pattern = if ($Branch) { "^$segment(/$segment)*$" } else { "^$segment$" }
    if ($name -cmatch $pattern -and $name -notin 'main', 'master') { return $true }
    Show-Message "使えない名前です: $name`n`n半角の小文字、数字、「-」「_」「.」を使ってください。main と master は使えません。" 'Warning'
    $false
}

function Get-FolderUri($project, $branch) {
    # VS Code identifies a Dev Container by the hex-encoded JSON of its host folder.
    $folder = "$($script:srcDir)/$project"
    $hostPath = "\\wsl.localhost\$script:distroName" + ($folder -replace '/', '\')
    $json = '{"hostPath":"' + $hostPath.Replace('\', '\\') + '","localDocker":false,"configFile":{"$mid":1,"path":"' +
        "$folder/.devcontainer/devcontainer.json" + '","scheme":"vscode-fileHost"}}'
    $hex = -join ([Text.Encoding]::UTF8.GetBytes($json) | ForEach-Object { $_.ToString('x2') })
    "vscode-remote://dev-container%2B$hex/workspaces/$project/work/$branch"
}
function Get-CodePath {
    "$env:LOCALAPPDATA\Programs\Microsoft VS Code\Code.exe", "$env:ProgramFiles\Microsoft VS Code\Code.exe" |
        Where-Object { Test-Path $_ } | Select-Object -First 1
}
function Open-Branch {
    if (-not $open.Enabled) { return }
    $code = Get-CodePath
    if (-not $code) { Show-Message 'VS Code が見つかりません。「セットアップ確認」を開いてください。' 'Error'; return }
    $project = $projectList.SelectedItem; $branch = $branchList.SelectedItem
    $uri = Get-FolderUri $project $branch
    Stop-AiWait
    if ($aiList.SelectedIndex -gt 0) {
        # A window that is already open may have a conversation in progress, so leave it as it is.
        if (Test-WindowOpen $branch) { $log.AppendText("すでに開いています。AI は VS Code の中で切り替えてください。`r`n") }
        else { Start-AiWait $project $uri $aiList.SelectedItem }
    }
    Start-Process $code -ArgumentList '--folder-uri', $uri
    $log.AppendText("VS Code で開いています: $project / $branch`r`n")
}

# Opens the chosen AI after the extension has started in the new window.
Add-Type @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class TtWindows {
    delegate bool Callback(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Callback callback, IntPtr data);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
    public static string[] Titles() {
        var titles = new List<string>();
        EnumWindows((window, data) => {
            var text = new StringBuilder(512);
            if (IsWindowVisible(window) && GetWindowText(window, text, 512) > 0) titles.Add(text.ToString());
            return true;
        }, IntPtr.Zero);
        return titles.ToArray();
    }
}
'@
function Test-WindowOpen($branch) {
    # The default title is "<file> - <folder> [<container>] - Visual Studio Code".
    $folder = [regex]::Escape(($branch -split '/')[-1])
    [bool]([TtWindows]::Titles() -match "(^|- )$folder \[.*Visual Studio Code")
}
$script:aiWait = $null
$aiTimer = New-Object Windows.Forms.Timer
$aiTimer.Interval = 1000
function Stop-AiWait {
    $aiTimer.Stop()
    if ($script:aiWait -and -not $script:aiWait.Process.HasExited) { $script:aiWait.Process.Kill() }
    $script:aiWait = $null
}
function Start-AiWait($project, $uri, $ai) {
    $extension = if ($ai -eq 'Claude Code') { 'Anthropic.claude-code' } else { 'GitHub.copilot-chat' }
    $info = New-Object Diagnostics.ProcessStartInfo 'wsl.exe'
    $info.Arguments = "-d $script:distroName --cd `"$scriptDir`" -- bash ./manage-projects.sh wait-extension $project $extension"
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $script:aiWait = @{ Process = [Diagnostics.Process]::Start($info); Uri = $uri; Ai = $ai }
    $aiTimer.Start()
    $log.AppendText("準備ができたら $ai を開きます。それまで、このランチャーを閉じないでください。`r`n")
}
function Open-Ai {
    if (-not $script:aiWait -or -not $script:aiWait.Process.HasExited) { return }
    $wait = $script:aiWait; $code = Get-CodePath
    Stop-AiWait
    if ($wait.Process.ExitCode -ne 0 -or -not $code) {
        $log.AppendText("$($wait.Ai) を自動で開けませんでした。VS Code の中から開いてください。`r`n"); return
    }
    # Both commands go to the last active window, so bring the right one to the front first.
    Start-Process $code -ArgumentList '--folder-uri', $wait.Uri
    Start-Sleep -Milliseconds 1500
    if ($wait.Ai -eq 'Claude Code') { Start-Process $code -ArgumentList '--open-url', 'vscode://anthropic.claude-code/open' }
    else { Start-Process (Join-Path (Split-Path $code) 'bin\code.cmd') -ArgumentList 'chat', '--reuse-window' -WindowStyle Hidden }
    $log.AppendText("$($wait.Ai) を開きました。`r`n")
}
# Remembers the choice on this PC.
$aiFile = Join-Path $env:APPDATA 'tokotachi-launcher\ai.txt'
function Read-Ai {
    $saved = if (Test-Path $aiFile) { ([IO.File]::ReadAllText($aiFile)).Trim() }
    $aiList.SelectedIndex = [Math]::Max(0, $aiList.Items.IndexOf("$saved"))
}
function Save-Ai {
    [void](New-Item -ItemType Directory -Force (Split-Path $aiFile))
    [IO.File]::WriteAllText($aiFile, $aiList.SelectedItem)
}

function Add-Branch($project, $branch) {
    if (Invoke-Action @('add-branch', $project, $branch)) { Update-List $project $branch } else { Update-List $project }
}
# Lets the user choose one of the items and enter a text. Returns both.
function Show-SelectDialog($title, $message, [string[]]$choices, $label) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = $title; $dialog.Font = $form.Font; $dialog.StartPosition = 'CenterParent'; $dialog.ClientSize = '460,366'
    $dialog.FormBorderStyle = 'FixedDialog'; $dialog.MaximizeBox = $false; $dialog.MinimizeBox = $false
    [void](New-Control Label $dialog 16 12 428 22 $message)
    $list = New-Control ListBox $dialog 16 38 428 200
    $list.Items.AddRange($choices); $list.SelectedIndex = 0
    [void](New-Control Label $dialog 16 250 428 22 $label)
    $box = New-Control TextBox $dialog 16 274 428 28
    $ok = New-Control Button $dialog 254 318 90 32 'OK'; $ok.DialogResult = 'OK'
    $cancel = New-Control Button $dialog 354 318 90 32 'キャンセル'; $cancel.DialogResult = 'Cancel'
    $dialog.AcceptButton = $ok; $dialog.CancelButton = $cancel
    $result = $dialog.ShowDialog($form)
    $values = $list.SelectedItem, $box.Text.Trim()
    $dialog.Dispose()
    if ($result -eq 'OK') { , $values }
}
$branchLabel = '最初のブランチ名（例: zabbix-design）'
function Get-Values($result, $key) {
    @($result.Lines | Where-Object { $_ -like "$key=*" } | ForEach-Object { $_.Substring($key.Length + 1) })
}
# Joins a project that already exists on GitHub or GitLab, including the ones the user was invited to.
function Add-RemoteProject($service) {
    $log.AppendText("$service のプロジェクトを調べています...`r`n")
    $result = Invoke-Action @('repositories', $service.ToLower())
    if (-not $result) { return }
    $base = if ($service -eq 'GitLab') { "$script:gitlab/" } else { 'https://github.com/' }
    $local = @($script:items | Where-Object { $_.Kind -eq 'project' -and "$($_.Value)".StartsWith($base) } | ForEach-Object { $_.Value.Substring($base.Length) })
    $all = @(Get-Values $result 'repository')
    $choices = @($all | Where-Object { $_ -notin $local })
    if (-not $choices) {
        $text = "$service に、追加できるプロジェクトが見つかりませんでした。"
        if ($all) { $text = "$service にあるプロジェクト（$($all.Count) 件）は、すべてこの PC に追加済みです。" }
        $how = if ($service -eq 'GitLab') { 'GitLab でメンバーに追加してもらってから' } else { 'GitHub で招待してもらい、届いた招待を承認してから' }
        Show-Message "$text`n`nほかの人のプロジェクトに参加するには、$how、もう一度開いてください。"
        return
    }
    $v = Show-SelectDialog "$service から選ぶ" 'この PC に追加するプロジェクト' $choices $branchLabel
    if (-not $v -or -not (Test-Name $v[1] -Branch)) { return }
    if (Invoke-Action @('clone-project', $v[0], $service.ToLower())) { Add-Branch ($v[0] -split '/')[-1] $v[1] } else { Update-List }
}
function New-Project($service) {
    $result = Invoke-Action @('owners', $service.ToLower())
    if (-not $result) { return }
    $owners = @(Get-Values $result 'owner')
    $group = if ($service -eq 'GitLab') { 'グループ' } else { '組織' }
    $which = if ($service -eq 'GitLab') { 'Maintainer 以上のグループ' } else { '作成できる組織' }
    $v = Show-InputDialog '新しく作る' "ひな形から、新しい $service リポジトリを作ります。`nすでにあるプロジェクトに参加する場合は「$service から選ぶ」を使ってください。" 'プロジェクト名（例: zabbix-monitor）', $branchLabel -choiceLabel "作成先（自分のアカウントか、$which）" -choices $owners
    if (-not $v -or -not (Test-Name $v[0]) -or -not (Test-Name $v[1] -Branch)) { return }
    $found = Invoke-Action @('find', $v[0], $service.ToLower())
    if (-not $found) { return }
    if (Get-Value $found 'local') { Show-Message 'この名前のプロジェクトは、すでに PC にあります。' 'Warning'; return }
    $name = "$($v[2])/$($v[0])"
    $same = Get-Values $found 'same'
    if ($name -in $same) { Show-Message "$name は、すでに $service にあります。`n「$service から選ぶ」で追加してください。" 'Warning'; return }
    $readers = if ($v[2] -eq $owners[0]) { '見られるのは、自分と、あとから招待した人だけです。' }
        else { "$group $($v[2]) のメンバーも、${group}の設定に応じて見られます。" }
    $question = "$service に、非公開（private）のリポジトリ $name を新しく作ります。`n$readers`n`nよいですか？"
    if ($same) {
        $question = "同じ名前のプロジェクトが、すでに $service にあります。`n`n$($same -join "`n")`n`n" +
            "これに参加する場合は「いいえ」を押し、「$service から選ぶ」を使ってください。`n`nつながりのない別のリポジトリ $name を、非公開で新しく作りますか？`n$readers"
    }
    if (-not (Confirm-Action $question)) { return }
    if (Invoke-Action @('create-project', $v[0], $service.ToLower(), $v[2])) { Add-Branch $v[0] $v[1] } else { Update-List }
}

# Shows what would be lost. The name must be typed when anything exists only on this PC.
function Confirm-Delete($name, $check, $summary, [switch]$AlwaysType) {
    $dirty = [int](Get-Value $check 'dirty'); $unpushed = [int](Get-Value $check 'unpushed'); $stash = [int](Get-Value $check 'stash')
    $notes = [int](Get-Value $check 'notes'); $matters = [int](Get-Value $check 'matters')
    $risky = ($dirty + $unpushed + $stash + $notes + $matters) -gt 0
    $text = "$summary`n先に、この作業を開いている VS Code を閉じてください。`n"
    if ($risky) {
        $text += "`n【注意】この PC にしかない次の作業は、元に戻せません。`n・コミットしていないファイル: $dirty 件`n・push していないコミット: $unpushed 件"
        if ($stash) { $text += "`n・stash: $stash 件" }
        if ($notes) { $text += "`n・AI が書いた、未整理の知識メモ: $notes 件" }
        if ($matters) { $text += "`n・AI が書いた、未整理の「後で決めること」: $matters 件" }
        if ($notes + $matters) {
            $text += "`n`nメモを残すには、削除をやめて、AI に次のように頼みます。`n" +
                "「未整理の遠方知識と知識DBを体系化して、`n　コミットと push をして」"
        }
    } else { $text += "`n未コミット、未 push の作業と、未整理の知識メモは、見つかりませんでした。" }
    if (-not $risky -and -not $AlwaysType) { return Confirm-Action "$text`n`n削除しますか？" }
    $typed = Show-InputDialog '削除の確認' $text "削除するには「$name」と入力してください"
    if (-not $typed) { return $false }
    if ($typed[0] -cne $name) { Show-Message '名前が一致しないため、削除しませんでした。'; return $false }
    $true
}
function Remove-Branch {
    $p = $projectList.SelectedItem; $b = $branchList.SelectedItem
    $check = Invoke-Action @('check-branch', $p, $b)
    if ($check -and (Confirm-Delete $b $check "$p のブランチ $b と作業フォルダを、PC から削除します。`n$(Get-Service $p) に push 済みのブランチは残ります。")) {
        [void](Invoke-Action @('delete-branch', $p, $b)); Update-List $p
    }
}
function Remove-Project {
    $p = $projectList.SelectedItem
    $check = Invoke-Action @('check-project', $p)
    if ($check -and (Confirm-Delete $p $check "$p のフォルダ、全ブランチ、コンテナを、PC から削除します。`n.env など git の対象外のファイルも消えます。`n$(Get-Service $p) のリポジトリは残ります。" -AlwaysType)) {
        [void](Invoke-Action @('delete-project', $p)); Update-List
    }
}
# Pulls main and recreates the container with the latest settings.
function Update-Project {
    $p = $projectList.SelectedItem; $b = $branchList.SelectedItem
    $text = "$p の開発環境を最新にします。`n`n・$(Get-Service $p) の main を取り込みます`n・コンテナを作り直します`n`n" +
        "先に、$p を開いている VS Code をすべて閉じてください。動作中の Claude Code やターミナルは終了します。`n`n" +
        "ファイル、ブランチ、ログイン、コンテナ内の Docker のデータは残ります。コンテナに手作業で追加したツールは消えます。`n`n更新しますか？"
    if (-not (Confirm-Action $text)) { return }
    if (-not (Invoke-Action @('update-project', $p))) { return }
    Update-List $p $b
    if ($b) { Open-Branch } else { Show-Message '更新しました。次に開くときに、新しいコンテナを作ります。' }
}
# On GitHub, goes through the login page, because a private repository shows only "404" to a browser
# that is not logged in. GitLab asks for the login by itself.
function Open-Web {
    $url = ($script:items | Where-Object { $_.Kind -eq 'project' -and $_.Project -eq $projectList.SelectedItem }).Value
    if ($url -like 'https://github.com/*') {
        Start-Process ('https://github.com/login?return_to=' + [Uri]::EscapeDataString(([Uri]$url).AbsolutePath))
    } elseif ((Get-Service $projectList.SelectedItem) -eq 'GitLab') { Start-Process $url }
    else { Show-Message "GitHub や、この PC に設定した GitLab のプロジェクトではありません。" 'Warning' }
}
function New-DesktopShortcut {
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) "$appTitle.lnk"))
    if ($embeddedFiles.Count) { $link.TargetPath = $env:TT_LAUNCHER } else {
        $link.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $link.Arguments = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptDir\open-project.ps1`""
    }
    if ($Distro) { $link.Arguments += " -Distro $Distro" }
    $link.WindowStyle = 7
    $link.IconLocation = "$env:SystemRoot\System32\shell32.dll,3"
    $link.Save()
    Show-Message "デスクトップに「$appTitle」を作りました。"
}

# Looks for a newer launcher without blocking the window. Being offline is not an error.
$versionUrl = "https://raw.githubusercontent.com/$templateRepo/main/tools/windows/version.txt"
$versionTimer = New-Object Windows.Forms.Timer
$versionTimer.Interval = 500
function Start-VersionCheck {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $client = New-Object Net.WebClient
        if ($client.Proxy) { $client.Proxy.Credentials = [Net.CredentialCache]::DefaultCredentials }
        $script:versionTask = $client.DownloadStringTaskAsync($versionUrl)
        $versionTimer.Start()
    } catch { }
}
function Show-NewVersion {
    if (-not $script:versionTask.IsCompleted) { return }
    $versionTimer.Stop()
    if ($script:versionTask.Status -ne 'RanToCompletion') { return }
    $latest = $script:versionTask.Result.Trim()
    if ($latest -notmatch '^\d+\.\d+\.\d+$' -or [version]$latest -le [version]$version) { return }
    $newVersion.Text = "新しい版 $latest があります（今は $version）。ここを押すと、入れ替え方を表示します。"
    $newVersion.Visible = $true
    $form.ClientSize = '640,524'
}
function Get-NewVersion {
    Show-Message ("ダウンロードのページと、今のランチャーがあるフォルダを開きます。`n`n1. ページの右上にあるダウンロードのボタンを押します。`n" +
        "2. このランチャーを閉じます。`n3. ダウンロードしたファイルを、今のファイルに上書きします。`n`nプロジェクト、ログイン、設定はそのまま残ります。")
    Start-Process "https://github.com/$templateRepo/blob/main/tools/windows/Tokotachi-Launcher.cmd"
    if ($env:TT_LAUNCHER -and (Test-Path $env:TT_LAUNCHER)) { Start-Process explorer.exe "/select,`"$env:TT_LAUNCHER`"" }
}

# Shows commands that the user runs in a terminal, because they need administrator rights.
function Show-Guide($title, $message, [string[]]$commands, $url, [switch]$Ubuntu) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = $title; $dialog.Font = $form.Font; $dialog.StartPosition = 'CenterParent'; $dialog.ClientSize = '700,440'
    $dialog.FormBorderStyle = 'FixedDialog'; $dialog.MaximizeBox = $false; $dialog.MinimizeBox = $false
    [void](New-Control Label $dialog 16 12 668 120 $message)
    $box = New-Control TextBox $dialog 16 140 668 240
    $box.Multiline = $true; $box.ReadOnly = $true; $box.ScrollBars = 'Both'; $box.WordWrap = $false
    $box.Font = New-Object Drawing.Font('Consolas', 9); $box.Text = $commands -join "`r`n"
    $copy = New-Control Button $dialog 16 392 150 32 'コマンドをコピー'
    $copy.Add_Click({ [Windows.Forms.Clipboard]::SetText($box.Text + "`r`n") })
    if ($Ubuntu) {
        $terminal = New-Control Button $dialog 176 392 150 32 'Ubuntu を開く'
        $terminal.Add_Click({ Start-Process wsl.exe -ArgumentList "-d $script:distroName --cd ~" })
    }
    $web = New-Control Button $dialog 336 392 150 32 '公式の説明'
    $web.Add_Click({ Start-Process $url })
    $close = New-Control Button $dialog 574 392 110 32 '閉じる'; $close.DialogResult = 'Cancel'
    $dialog.CancelButton = $close
    [void]$dialog.ShowDialog($form); $dialog.Dispose()
}
function Show-WslGuide {
    Show-Guide 'WSL と Ubuntu の準備' ("1. スタートボタンを右クリックし、「ターミナル（管理者）」を開きます。`n2. 次のコマンドを貼り付けて実行します。`n" +
        "3. 終わったら PC を再起動し、スタートメニューから Ubuntu を開いて、ユーザー名とパスワードを決めます。`n4. この画面に戻り、「もう一度確認」を押します。") `
        'wsl --install -d Ubuntu-24.04' 'https://learn.microsoft.com/ja-jp/windows/wsl/install'
}
function Show-DockerGuide($state) {
    $url = 'https://docs.docker.com/engine/install/ubuntu/'
    $restart = "wsl --terminate $script:distroName"
    if ($state -eq 'stopped') {
        Show-Guide 'Docker の起動' "Docker は入っていますが、動いていません。`n「Ubuntu を開く」を押し、次のコマンドを実行してください。" 'sudo service docker start' $url -Ubuntu
    } elseif ($state -eq 'denied') {
        Show-Guide 'Docker を使う権限' ("Docker を使う権限がありません。「Ubuntu を開く」を押し、次のコマンドを実行してください。`n" +
            "終わったら、Windows のターミナルで「$restart」を実行すると反映されます。`n`n※ docker グループのユーザーは、Ubuntu の中で管理者相当の操作ができます。") 'sudo usermod -aG docker $USER' $url -Ubuntu
    } else {
        Show-Guide 'Docker の準備' ("「Ubuntu を開く」を押し、次のコマンドをまとめて貼り付けて実行してください。Ubuntu のパスワードを聞かれます。`n" +
            "終わったら、Windows のターミナルで「$restart」を実行すると反映されます。`n`n※ docker グループのユーザーは、Ubuntu の中で管理者相当の操作ができます。") @(
            'sudo apt-get update && sudo apt-get install -y ca-certificates curl && \'
            'sudo install -m 0755 -d /etc/apt/keyrings && \'
            'sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc && \'
            'sudo chmod a+r /etc/apt/keyrings/docker.asc && \'
            'echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo $VERSION_CODENAME) stable" | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null && \'
            'sudo apt-get update && \'
            'sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin && \'
            'sudo usermod -aG docker $USER'
        ) $url -Ubuntu
    }
}
function Install-VSCode {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { Start-Process 'https://code.visualstudio.com/'; return }
    if (Confirm-Action "Microsoft の winget を使って、VS Code をこの PC に入れます。よいですか？") {
        Invoke-Visible 'winget.exe' 'install --id Microsoft.VisualStudioCode --exact --source winget --scope user'
    }
}
$extensions = 'ms-vscode-remote.remote-containers', 'ms-vscode-remote.remote-wsl'
function Invoke-Code($arguments) {
    $cli = Join-Path (Split-Path (Get-CodePath)) 'bin\code.cmd'
    Invoke-Hidden 'cmd.exe' "/d /c `"`"$cli`" $arguments 2>&1`""
}
function Install-Extensions([string[]]$missing) {
    if (-not (Confirm-Action ("VS Code に次の拡張機能を入れます。よいですか？`n`n" + ($missing -join "`n")))) { return }
    $result = Invoke-Code (($missing | ForEach-Object { "--install-extension $_" }) -join ' ')
    if ($result.Code -ne 0) { Show-Message ("拡張機能を入れられませんでした。`n`n" + (($result.Lines | Select-Object -Last 6) -join "`n")) 'Error' }
}

# Returns the setup items in order. State is ok, ng or wait (a previous item comes first).
function Get-SetupItems {
    function New-SetupItem($name, $state, $detail, $label, $fix) {
        [pscustomobject]@{ Name = $name; State = $state; Detail = $detail; Label = $label; Fix = $fix }
    }
    $found = Get-Distro; $docker = ''; $check = $null
    if (-not $found) { New-SetupItem 'WSL と Ubuntu' 'ng' 'Ubuntu が入っていません' '手順を見る' { Show-WslGuide } }
    elseif ($found.Version -ne 2) {
        New-SetupItem 'WSL と Ubuntu' 'ng' "$($found.DistributionName) が WSL 1 です" '手順を見る' {
            Show-Guide 'WSL 2 への変更' 'Windows のターミナルで、次のコマンドを実行してください。' "wsl --set-version $((Get-Distro).DistributionName) 2" 'https://learn.microsoft.com/ja-jp/windows/wsl/install'
        }
    } else {
        $check = Invoke-Backend @('check') -Quiet
        $docker = Get-Value $check 'docker'
        if ($check.Code -ne 0) { New-SetupItem 'WSL と Ubuntu' 'ng' ('確認できません: ' + ($check.Lines | Select-Object -Last 1)) '手順を見る' { Show-WslGuide } }
        elseif ((Get-Value $check 'uid') -ne '1000') { New-SetupItem 'WSL と Ubuntu' 'ng' 'Ubuntu のユーザー作成が済んでいません' '手順を見る' { Show-WslGuide }; $docker = '' }
        else { New-SetupItem 'WSL と Ubuntu' 'ok' $found.DistributionName }
    }

    $script:dockerState = $docker
    switch ($docker) {
        'ok' { New-SetupItem 'Docker' 'ok' '動いています' }
        '' { New-SetupItem 'Docker' 'wait' 'Ubuntu の準備のあとに確認します' }
        default {
            $detail = @{ missing = '入っていません'; stopped = '動いていません'; denied = '使う権限がありません' }[$docker]
            New-SetupItem 'Docker' 'ng' $detail '手順を見る' { Show-DockerGuide $script:dockerState }
        }
    }

    if (Get-CodePath) {
        New-SetupItem 'VS Code' 'ok' '入っています'
        $installed = (Invoke-Code '--list-extensions').Lines
        $script:missingExtensions = @($extensions | Where-Object { $_ -notin $installed })
        if ($script:missingExtensions) { New-SetupItem 'VS Code の拡張機能' 'ng' "$($script:missingExtensions.Count) 個足りません" '入れる' { Install-Extensions $script:missingExtensions } }
        else { New-SetupItem 'VS Code の拡張機能' 'ok' 'Dev Containers、WSL' }
    } else {
        New-SetupItem 'VS Code' 'ng' '入っていません' '入れる' { Install-VSCode }
        New-SetupItem 'VS Code の拡張機能' 'wait' 'VS Code のあとに確認します'
    }

    # One of the two services is enough.
    if ($docker -ne 'ok') {
        New-SetupItem 'GitHub へのログイン' 'wait' 'Docker のあとに確認します'
        New-SetupItem 'GitLab へのログイン' 'wait' 'Docker のあとに確認します'
    } else {
        $hub = Get-Value $check 'user'; $lab = Get-Value $check 'gitlabuser'
        $script:gitlab = Get-Value $check 'gitlab'
        if ($hub) { New-SetupItem 'GitHub へのログイン' 'ok' $hub }
        elseif ($lab) { New-SetupItem 'GitHub へのログイン' 'opt' '使う場合だけ' 'ログイン' { Start-GitHubLogin } }
        else { New-SetupItem 'GitHub へのログイン' 'ng' 'GitLab だけを使う場合は不要' 'ログイン' { Start-GitHubLogin } }
        if ($lab) {
            $note = if (Get-Value $check 'gitlabmode') { '（証明書を無視）' }
            New-SetupItem 'GitLab へのログイン' 'ok' "$lab$note" '設定を変える' { Start-GitLabLogin }
        } elseif ($script:gitlab) {
            $reason = Get-Value $check 'gitlaberror'
            $detail = if ($reason -match '接続') { '接続できません' } elseif ($reason -match '証明書') { '証明書を確認できません' } else { 'ログインを確認できません' }
            New-SetupItem 'GitLab へのログイン' 'ng' $detail '設定を変える' { Start-GitLabLogin }
        } else { New-SetupItem 'GitLab へのログイン' 'opt' '使う場合だけ' '設定' { Start-GitLabLogin } }
    }

    $template = if ($docker -eq 'ok') { Get-Value $check 'template' }
    if (-not $template) { New-SetupItem 'ひな形の閲覧' 'wait' 'ログインのあとに確認します' }
    elseif ($template -eq 'ok') { New-SetupItem 'ひな形の閲覧' 'ok' $templateRepo }
    else {
        New-SetupItem 'ひな形の閲覧' 'ng' "$templateRepo を見られません" '対処を見る' {
            Show-Message "GitHub の $templateRepo を取得できません。`nネットワークの接続を確認してください。" 'Warning'
        }
    }
}

function Show-Setup {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = 'セットアップ確認'; $dialog.Font = $form.Font; $dialog.StartPosition = 'CenterParent'; $dialog.ClientSize = '640,402'
    $dialog.FormBorderStyle = 'FixedDialog'; $dialog.MaximizeBox = $false; $dialog.MinimizeBox = $false
    $summary = New-Control Label $dialog 16 14 608 24
    $panel = New-Control Panel $dialog 0 48 640 294
    $again = New-Control Button $dialog 374 354 130 32 'もう一度確認'
    $close = New-Control Button $dialog 514 354 110 32 '閉じる'; $close.DialogResult = 'Cancel'
    $dialog.CancelButton = $close
    $update = {
        $summary.Text = '確認しています...'; $panel.Controls.Clear()
        $again.Enabled = $false; $close.Enabled = $false; $dialog.Refresh()
        $list = @(Get-SetupItems); $y = 0
        foreach ($item in $list) {
            $mark = New-Control Label $panel 16 ($y + 6) 70 24 @{ ok = '✓ OK'; ng = '× 必要'; wait = '－ 未確認'; opt = '－ 任意' }[$item.State]
            $mark.ForeColor = @{ ok = 'DarkGreen'; ng = 'Firebrick'; wait = 'DimGray'; opt = 'DimGray' }[$item.State]
            [void](New-Control Label $panel 92 ($y + 6) 160 24 $item.Name)
            [void](New-Control Label $panel 256 ($y + 6) 250 24 $item.Detail)
            if ($item.Fix) {
                $button = New-Control Button $panel 514 $y 110 32 $item.Label
                $button.Tag = $item.Fix
                $button.Add_Click({ $panel.Enabled = $false; try { & $this.Tag } finally { $panel.Enabled = $true }; & $update })
            }
            $y += 42
        }
        $left = @($list | Where-Object State -notin 'ok', 'opt').Count
        $summary.Text = if ($left) { "あと $left 項目です。上から順に進めてください。" } else { '準備は完了しています。' }
        $again.Enabled = $true; $close.Enabled = $true
    }
    $again.Add_Click({ & $update })
    $dialog.Add_Shown({ & $update })
    $dialog.Add_FormClosing({ if ($script:busy) { $_.Cancel = $true } })
    [void]$dialog.ShowDialog($form); $dialog.Dispose()
    if (Get-Distro) { Update-List }
}

$projectList.Add_SelectedIndexChanged({ Update-Branches })
$branchList.FormattingEnabled = $true
$branchList.Add_Format({ if ("$($projectList.SelectedItem)/$($_.ListItem)" -in $script:merged) { $_.Value = "$($_.ListItem)（マージ済み）" } })
$branchList.Add_SelectedIndexChanged({ Update-Buttons })
$branchList.Add_DoubleClick({ Open-Branch })
$open.Add_Click({ Open-Branch })
$aiTimer.Add_Tick({ Open-Ai })
Read-Ai
$aiList.Add_SelectionChangeCommitted({ Save-Ai })
$addMenu = New-Object Windows.Forms.ContextMenuStrip
$addMenu.Font = $form.Font
$addMenu.Items.Add('GitHub から選ぶ（すでにあるプロジェクト）...').Add_Click({ Add-RemoteProject 'GitHub' })
$addMenu.Items.Add('GitHub に新しく作る...').Add_Click({ New-Project 'GitHub' })
[void]$addMenu.Items.Add('-')
$addMenu.Items.Add('GitLab から選ぶ（すでにあるプロジェクト）...').Add_Click({ Add-RemoteProject 'GitLab' })
$addMenu.Items.Add('GitLab に新しく作る...').Add_Click({ New-Project 'GitLab' })
$addProject.Add_Click({ $addMenu.Show($addProject, 0, $addProject.Height) })
$addBranch.Add_Click({
    $v = Show-InputDialog 'ブランチを追加' "$($projectList.SelectedItem) の最新の main から作ります。" 'ブランチ名（例: zabbix-notify、feat/notify）'
    if ($v -and (Test-Name $v[0] -Branch)) { Add-Branch $projectList.SelectedItem $v[0] }
})
$deleteBranch.Add_Click({ Remove-Branch })
$deleteProject.Add_Click({ Remove-Project })
$updateProject.Add_Click({ Update-Project })
$openWeb.Add_Click({ Open-Web })
$setup.Add_Click({ Show-Setup })
$shortcut.Add_Click({ New-DesktopShortcut })
$versionTimer.Add_Tick({ Show-NewVersion })
$newVersion.Add_LinkClicked({ Get-NewVersion })
$refresh.Add_Click({ Update-List; Remove-MergedBranches })
$form.Add_Shown({ Start-VersionCheck; if (Get-Distro) { Update-List; Remove-MergedBranches } else { Update-Buttons; Show-Setup } })
$form.Add_FormClosing({ if ($script:busy) { $_.Cancel = $true; Show-Message '処理が終わるまでお待ちください。' } })
$form.Add_FormClosed({ Stop-AiWait })

# Dot-source this file to test the functions without showing the window.
if ($MyInvocation.InvocationName -ne '.') { [void]$form.ShowDialog() }
