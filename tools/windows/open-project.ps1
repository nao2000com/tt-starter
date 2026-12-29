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
$script:items = @(); $script:merged = @(); $script:outdated = @(); $script:srcDir = ''; $script:gitlab = ''; $script:busy = $false; $script:closed = @()

function New-Control($type, $parent, $x, $y, $w, $h, $text = '') {
    $c = New-Object "Windows.Forms.$type"
    $c.SetBounds($x, $y, $w, $h); $c.Text = $text
    $parent.Controls.Add($c); $c
}

$form = New-Object Windows.Forms.Form
$form.Text = "$appTitle $version"; $form.ClientSize = '640,580'; $form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false
$form.Font = New-Object Drawing.Font('Yu Gothic UI', 10)

$projectTitle = New-Control Label $form 16 12 290 22 'プロジェクト'
[void](New-Control Label $form 334 12 290 22 'ブランチ（ダブルクリックで開く）')
$projectList = New-Control TreeView $form 16 36 290 200
$projectList.HideSelection = $false; $projectList.ShowLines = $false; $projectList.FullRowSelect = $true
$projectList.ShowNodeToolTips = $true; $projectList.ItemHeight = 20; $projectList.Indent = 16
$branchList = New-Control ListBox $form 334 36 290 200
$projectList.Height = $branchList.Height
# Windows shows the chosen project only in a pale gray while another control is in use.
$projectList.DrawMode = 'OwnerDrawText'
$projectList.Add_DrawNode({
    $_.DrawDefault = $_.Node -ne $projectList.SelectedNode -or -not $projectList.Enabled
    if ($_.DrawDefault -or $_.Bounds.Height -eq 0) { return }
    $area = New-Object Drawing.Rectangle $_.Bounds.X, $_.Bounds.Y, ($projectList.ClientSize.Width - $_.Bounds.X), $_.Bounds.Height
    $_.Graphics.FillRectangle([Drawing.SystemBrushes]::Highlight, $area)
    [Windows.Forms.TextRenderer]::DrawText($_.Graphics, $_.Node.Text, $projectList.Font, $area, [Drawing.SystemColors]::HighlightText, 'Left, VerticalCenter, NoPrefix, EndEllipsis')
})
$addProject = New-Control Button $form 16 244 66 32 '追加...'
$deleteProject = New-Control Button $form 88 244 142 32 'プロジェクトを削除'
$openWeb = New-Control Button $form 236 244 70 32 'GitHub'
$addBranch = New-Control Button $form 334 244 142 32 '追加...'
$deleteBranch = New-Control Button $form 482 244 142 32 'ブランチを削除'
$rulesText = New-Control Label $form 16 290 470 22
$rulesNote = New-Control Label $form 16 312 470 22
$rulesText.AutoEllipsis = $true; $rulesNote.AutoEllipsis = $true
$rulesMain = New-Control Button $form 494 294 130 32
$rulesStop = New-Control Button $form 512 294 112 32 '外す...'
$open = New-Control Button $form 16 344 290 44 'VS Code で開く'
$updateProject = New-Control Button $form 334 344 290 44 '開発環境を更新'
$open.Font = New-Object Drawing.Font('Yu Gothic UI', 12, [Drawing.FontStyle]::Bold)
$auto = New-Control CheckBox $form 18 396 606 26 '自動承認（危険かどうかを AI が判断し、確認の回数を減らす）'
$log = New-Control TextBox $form 16 430 608 90
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Vertical'
$progress = New-Control ProgressBar $form 16 536 134 22
$progress.Style = 'Marquee'; $progress.Visible = $false
$setup = New-Control Button $form 160 530 168 32 'セットアップ確認'
$shortcut = New-Control Button $form 334 530 186 32 'デスクトップに置く'
$refresh = New-Control Button $form 526 530 98 32 '再読み込み'

$newVersion = New-Control LinkLabel $form 16 572 608 24
$newVersion.Visible = $false

function Show-Message($text, $icon = 'Information') {
    [void][Windows.Forms.MessageBox]::Show($form, $text, $appTitle, 'OK', $icon)
}
function Confirm-Action($text) {
    [Windows.Forms.MessageBox]::Show($form, $text, $appTitle, 'YesNo', 'Question') -eq 'Yes'
}
function Show-InputDialog($title, $message, [string[]]$labels, $value = '', $lists = @()) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = $title; $dialog.Font = $form.Font; $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'; $dialog.MaximizeBox = $false; $dialog.MinimizeBox = $false
    $height = 24 + 22 * @($message -split "`n").Count
    [void](New-Control Label $dialog 16 12 428 $height $message)
    $y = $height + 16
    # The chosen items are returned after the texts.
    $combos = foreach ($list in $lists) {
        [void](New-Control Label $dialog 16 $y 428 22 $list.Label)
        $combo = New-Control ComboBox $dialog 16 ($y + 24) 428 28
        $combo.DropDownStyle = 'DropDownList'; $combo.Items.AddRange([string[]]$list.Items)
        $combo.SelectedIndex = [Math]::Max(0, [Array]::IndexOf([string[]]$list.Items, "$($list.Selected)"))
        $combo
        $y += 62
    }
    $boxes = foreach ($label in $labels) {
        [void](New-Control Label $dialog 16 $y 428 22 $label)
        New-Control TextBox $dialog 16 ($y + 24) 428 28
        $y += 62
    }
    if ($boxes) { @($boxes)[0].Text = $value }
    $ok = New-Control Button $dialog 254 ($y + 4) 90 32 'OK'; $ok.DialogResult = 'OK'
    $cancel = New-Control Button $dialog 354 ($y + 4) 90 32 'キャンセル'; $cancel.DialogResult = 'Cancel'
    $dialog.AcceptButton = $ok; $dialog.CancelButton = $cancel
    $dialog.ClientSize = New-Object Drawing.Size(460, ($y + 50))
    $result = $dialog.ShowDialog($form)
    $values = @($boxes | Where-Object { $_ } | ForEach-Object { $_.Text.Trim() })
    foreach ($combo in $combos) { $values += $combo.SelectedItem }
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
    $hasProject = -not $script:busy -and $null -ne (Get-Project)
    $hasBranch = $hasProject -and $null -ne $branchList.SelectedItem
    foreach ($c in $deleteProject, $openWeb, $addBranch, $updateProject, $rulesMain, $rulesStop, $auto) { $c.Enabled = $hasProject }
    foreach ($c in $deleteBranch, $open) { $c.Enabled = $hasBranch }
    $openWeb.Text = Get-Service (Get-Project)
    $auto.Checked = (Get-AutoItem (Get-Project)).Value -eq 'on'
    Update-Rules
}
function Get-AutoItem($project) {
    $script:items | Where-Object { $_.Kind -eq 'auto' -and $_.Project -eq $project } | Select-Object -First 1
}
# The common rules of the chosen project.
function Get-RulesState($project) {
    $row = $script:items | Where-Object { $_.Kind -eq 'rules' -and $_.Project -eq $project } | Select-Object -First 1
    if (-not $row) { return }
    $url, $day, $branch, $behind = $row.More | ForEach-Object { if ($_ -eq '-') { '' } else { $_ } }
    $base = if ((Get-Service $project) -eq 'GitLab') { "$script:gitlab/" } else { 'https://github.com/' }
    # Only a repository on the service of the project can be updated from here.
    $repository = if ($url.StartsWith($base)) { $url.Substring($base.Length) } else { '' }
    [pscustomobject]@{
        Kind = $row.Value; Url = $url; Day = $day; Branch = $branch; Repository = $repository
        Source = if ($repository) { $repository } elseif ($url) { $url } else { '取り込み元が不明' }
        # Merged on the server, but main on this PC is still the old one.
        Behind = $behind -or ($branch -and "$project/$branch" -in $script:merged)
    }
}
# Shows the state of the common rules and only the buttons that make sense for it.
function Update-Rules {
    $state = Get-RulesState (Get-Project)
    $main = ''; $stop = $false
    if (-not $state) {
        $text = ''; $node = $projectList.SelectedNode
        if ($node -and $node.Nodes.Count) {
            $text = if ($node.ToolTipText) { "共通ルール: $($node.ToolTipText)" } else { '共通ルールを使っていないプロジェクト' }
            $text += "`nこの PC にあるプロジェクト: $($node.Nodes.Count) 個"
        }
    }
    elseif ($state.Kind -eq 'own') { $text = "共通ルール: このプロジェクトで書いています`nほかのプロジェクトに配るためのルールです" }
    else {
        $used = $state.Kind -eq 'used'
        $text = if ($used) { "共通ルール: $($state.Source)" } else { '共通ルール: 使っていません' }
        if ($state.Behind) { $text += "`nmain で変更されました。「開発環境を更新」で反映します" }
        elseif ($state.Branch) {
            $what = if ($state.Branch -eq 'stop-common-rules') { '取り外し' } elseif ($used) { '更新' } else { '適用' }
            $text += "`n${what}の取り込み待ち（main に入ると反映されます）"; $main = 'ブランチを開く'
        } elseif ($used) {
            $stop = $true
            if ((Get-Project) -in $script:outdated) { $text += "`n新しい版があります"; $main = '更新する...' }
            elseif ($state.Day) { $text += "`n$($state.Day) に検査した版" }
        } else { $text += "`n会社やチームの決まりを AI に守らせることができます（任意）"; $main = '適用する...' }
    }
    # Separate lines, so that a long name does not push the state out of sight.
    $rulesText.Text, $rulesNote.Text = ($text + "`n") -split "`n" | Select-Object -First 2
    $rulesMain.Text = $main; $rulesMain.Visible = [bool]$main; $rulesStop.Visible = $stop
    $rulesMain.Left = if ($stop) { 376 } else { 494 }
    $rulesText.Width = $(if ($main) { $rulesMain.Left } elseif ($stop) { $rulesStop.Left } else { 624 }) - 24
    $rulesNote.Width = $rulesText.Width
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
# The setup window covers the log, so it shows the latest line and the time itself.
$script:setupStatus = $null
function Invoke-Hidden($file, $arguments, [switch]$Quiet) {
    Set-Busy $true
    $watch = [Diagnostics.Stopwatch]::StartNew(); $latest = '処理しています'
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
                if ($script:setupStatus -and -not $Quiet) {
                    $text = "$latest`n経過 $($watch.Elapsed.ToString('mm\:ss'))"
                    if ($script:setupStatus.Text -ne $text) { $script:setupStatus.Text = $text }
                }
                [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30; continue
            }
            if ($null -eq $read.Result) { break }
            $lines.Add($read.Result)
            # Lines such as "owner=name" are data for this window, not messages for the user.
            if (-not $Quiet -and $read.Result -cnotmatch '^[a-z]+=') { $log.AppendText($read.Result + "`r`n"); $latest = $read.Result }
            $read = $process.StandardOutput.ReadLineAsync()
        }
        $process.WaitForExit()
        [pscustomobject]@{ Code = $process.ExitCode; Lines = $lines.ToArray() }
    } finally { Set-Busy $false; if ($script:setupStatus) { $script:setupStatus.Text = '' } }
}
function Invoke-Backend([string[]]$arguments, [switch]$Quiet, [switch]$Root) {
    $found = Get-Distro
    if (-not $found) {
        return [pscustomobject]@{ Code = 127; Lines = @('WSL の Ubuntu が見つかりません。「セットアップ確認」を開いてください。') }
    }
    $script:distroName = $found.DistributionName
    $user = if ($Root) { '-u root ' }
    Invoke-Hidden 'wsl.exe' "-d $script:distroName $user--cd `"$scriptDir`" -- bash -c `"exec bash ./manage-projects.sh $($arguments -join ' ') 2>&1`"" -Quiet:$Quiet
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
    if ($result.Code -in 10, 12, 13) {
        switch ($result.Code) {
            10 { Start-GitHubLogin }
            12 { Start-GitLabLogin }
            13 {
                if (-not (Confirm-Action "共通ルールの検査には、AI へのログインが必要です。`n`n今、Claude Code にログインしますか？`n`nGitHub Copilot で検査する場合は「いいえ」を押し、Copilot を使えるアカウントで GitHub にログインしてください。")) { return $null }
                Invoke-Visible 'wsl.exe' "-d $script:distroName --cd `"$scriptDir`" -- bash ./manage-projects.sh login-ai"
            }
        }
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
    if (-not $project) { $project = (Get-Project) }
    $result = Invoke-Backend @('list') -Quiet
    if ($result.Code -ne 0) { Show-Message ("一覧を取得できませんでした。`n`n" + ($result.Lines -join "`n")) 'Error'; return }
    $script:items = @($result.Lines | ForEach-Object {
        $f = $_ -split "`t"; [pscustomobject]@{ Kind = $f[0]; Project = $f[1]; Value = $f[2]; More = @($f | Select-Object -Skip 3) }
    })
    $script:srcDir = ($script:items | Where-Object Kind -eq 'src').Project
    $script:gitlab = "$(($script:items | Where-Object Kind -eq 'gitlab').Project)"
    $existing = @($script:items | Where-Object Kind -eq 'branch' | ForEach-Object { "$($_.Project)/$($_.Value)" })
    $script:merged = @($script:merged | Where-Object { $_ -in $existing })
    Update-Tree $project
    Update-Branches $branch
}
# Lists the projects below the common rules that they use. Only the view is a tree: the folders
# and the repositories are side by side. Without any common rules it is a plain list.
function Update-Tree($project) {
    $heading = if (-not $project -and $projectList.SelectedNode) { $projectList.SelectedNode.Name }
    $entries = @(foreach ($i in $script:items | Where-Object Kind -eq 'project') {
        $state = Get-RulesState $i.Project; $key = ''; $source = ''; $note = ''; $order = 1
        if ($state.Kind -eq 'own') { $key = if ($i.Value) { $i.Value } else { $i.Project }; $source = $key -replace '^https?://[^/]+/'; $note = 'ルールを書く場所'; $order = 0 }
        elseif ($state.Kind -eq 'used') { $key = if ($state.Url) { $state.Url } else { '?' }; $source = $state.Source }
        if ($state.Behind) { $note = '反映待ち' }
        elseif ($state.Branch) { $note = if ($state.Branch -eq 'stop-common-rules') { '取り外し待ち' } elseif ($key) { '更新待ち' } else { '適用待ち' } }
        elseif ($i.Project -in $script:outdated) { $note = '新しい版あり' }
        [pscustomobject]@{ Project = $i.Project; Key = $key.ToLower(); Source = $source; Order = $order
            Text = if ($note) { "$($i.Project)（$note）" } else { $i.Project } }
    })
    $groups = @($entries | Where-Object Key | Group-Object Key | ForEach-Object {
        $source = $_.Group[0].Source
        [pscustomobject]@{ Key = $_.Name; Source = $source; Text = ($source -split '/')[-1]; Entries = @($_.Group | Sort-Object Order, Project) }
    })
    # The short name is enough unless two owners use the same one.
    foreach ($same in $groups | Group-Object Text | Where-Object Count -gt 1) { foreach ($g in $same.Group) { $g.Text = $g.Source } }
    $groups = @($groups | Sort-Object Text)
    $rest = @($entries | Where-Object { -not $_.Key })
    $projectTitle.Text = if ($groups) { 'プロジェクト（共通ルールごと）' } else { 'プロジェクト' }
    if ($groups -and $rest) { $groups += [pscustomobject]@{ Key = '-'; Source = ''; Text = '共通ルールなし'; Entries = $rest } }
    $add = { param($nodes, $entry) $node = $nodes.Add($entry.Project, $entry.Text); $node.Tag = $entry.Project; $node.ToolTipText = $entry.Text }
    $script:filling = $true
    $projectList.BeginUpdate()
    try {
        $projectList.Nodes.Clear(); $projectList.ShowRootLines = [bool]$groups
        foreach ($g in $groups) {
            # A project cannot have a name with a colon.
            $node = $projectList.Nodes.Add(":$($g.Key)", $g.Text); $node.ToolTipText = $g.Source
            foreach ($entry in $g.Entries) { & $add $node.Nodes $entry }
            if ($node.Name -notin $script:closed) { $node.Expand() }
        }
        if (-not $groups) { foreach ($entry in $rest) { & $add $projectList.Nodes $entry } }
        $selected = @($projectList.Nodes.Find("$(if ($project) { $project } else { $heading })", $true))[0]
        # The first project, not its heading.
        if (-not $selected) { $selected = $projectList.Nodes | ForEach-Object { if ($_.Nodes.Count) { $_.Nodes[0] } else { $_ } } | Select-Object -First 1 }
        $projectList.SelectedNode = $selected
        if ($projectList.Nodes.Count -and $selected -and $selected.Parent -and $selected.Parent.Index -eq 0 -and $selected.Index -lt 8) { $projectList.TopNode = $projectList.Nodes[0] }
    } finally { $projectList.EndUpdate(); $script:filling = $false }
}
# The chosen project, or nothing when a heading is chosen.
function Get-Project { if ($projectList.SelectedNode) { $projectList.SelectedNode.Tag } }
function Update-Branches($branch) {
    $branchList.Items.Clear()
    foreach ($i in $script:items | Where-Object { $_.Kind -eq 'branch' -and $_.Project -eq (Get-Project) }) {
        [void]$branchList.Items.Add($i.Value)
    }
    if ($branch -and $branchList.Items.Contains($branch)) { $branchList.SelectedItem = $branch }
    elseif ($branchList.Items.Count) { $branchList.SelectedIndex = 0 }
    Update-Buttons
}

# Offers to delete the branches whose pull request is merged. Declined ones stay marked in the list,
# and so do those with knowledge notes that would be lost.
# With -Quiet, used when the window comes back to the front, it speaks only about branches
# that it has not asked about yet.
$script:asked = @(); $script:lookForMerged = $false; $script:mergedWatch = [Diagnostics.Stopwatch]::StartNew()
function Remove-MergedBranches([switch]$Quiet) {
    $script:mergedWatch.Restart()
    if (-not $Quiet) { $log.AppendText("マージ済みのブランチを調べています...`r`n"); $script:asked = @() }
    $found = @((Invoke-Backend @('merged') -Quiet).Lines | Where-Object { $_ -match "^(merged|kept)`t" } | ForEach-Object {
        $f = $_ -split "`t"; [pscustomobject]@{ Kept = $f[0] -eq 'kept'; Project = $f[1]; Branch = $f[2]; Ignored = @($f[3] -split '\|' | Where-Object { $_ })
            Pipeline = $f[4]; Workflow = $f[5]; Key = "$($f[1])/$($f[2]) $($f[4] -replace 'ok')" }
    })
    $script:merged = @($found | ForEach-Object { "$($_.Project)/$($_.Branch)" })
    # Asks again when a workflow that was running has ended.
    $found = @($found | Where-Object { $_.Key -notin $script:asked })
    $script:asked += @($found | ForEach-Object Key)
    if ($found) { Update-Branches $branchList.SelectedItem }
    if (-not $found) { if (-not $Quiet) { $log.AppendText("片付けるブランチは見つかりませんでした。`r`n") }; return }
    $text = "マージ済みのブランチが $($found.Count) つあります。PC から片付けますか？`n"
    foreach ($m in $found | Select-Object -First 10) {
        $text += "`n・$($m.Project) / $($m.Branch)"
        if ($m.Kept) {
            $text += "`n　　整理前の知識メモなどは消さずに、次に作るブランチへ引き継ぎます"
            $m.Ignored = @($m.Ignored | Where-Object { $_ -notmatch '^(prompts/memory/var|shared/kdb/backlog/data)/' })
        }
        if ($m.Ignored) {
            $text += "`n　　一緒に消える、git の対象外のもの: " + (($m.Ignored | Select-Object -First 5) -join '、')
            if ($m.Ignored.Count -gt 5) { $text += " ほか $($m.Ignored.Count - 5) 件" }
        }
        if ($m.Pipeline -eq 'failed') { $text += "`n　　【注意】マージ後の自動処理（$($m.Workflow)）が、失敗か中止になっています" }
        if ($m.Pipeline -eq 'running') { $text += "`n　　マージ後の自動処理（$($m.Workflow)）が、まだ終わっていません" }
    }
    if ($found.Count -gt 10) { $text += "`n・ほか $($found.Count - 10) つ" }
    if ($found | Where-Object Pipeline -eq 'failed') {
        $text += "`n`n自動処理が失敗していても、片付けて問題ありません。GitHub や GitLab の画面で原因を確かめ、やり直すか、新しいブランチで直してください。"
    }
    if ($found | Where-Object Pipeline -eq 'running') {
        $text += "`n`n自動処理の結果を見てから片付けるときは「いいえ」を押してください。終わったあとにランチャーへ戻ると、もう一度聞きます。"
    }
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
    $project = (Get-Project); $branch = $branchList.SelectedItem
    $uri = Get-FolderUri $project $branch
    Start-Process $code -ArgumentList '--folder-uri', $uri
    Start-Approval $project
    $script:lookForMerged = $true
    $log.AppendText("VS Code で開いています: $project / $branch`r`n")
}

# Hands the choice about approvals to the container while VS Code opens it. The first time this
# waits for minutes, so it does not block the window. It goes on when the window is closed.
$script:approvals = @()
$approvalTimer = New-Object Windows.Forms.Timer
$approvalTimer.Interval = 1000
function Start-Approval($project) {
    if ($script:approvals | Where-Object Project -eq $project) { return }
    $info = New-Object Diagnostics.ProcessStartInfo 'wsl.exe'
    $info.Arguments = "-d $script:distroName --cd `"$scriptDir`" -- bash -c `"exec bash ./manage-projects.sh apply-auto $project 2>&1`""
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $process = [Diagnostics.Process]::Start($info)
    $process.StandardInput.Close()
    $script:approvals += [pscustomobject]@{ Project = $project; Process = $process }
    $approvalTimer.Start()
}
function Show-Approvals {
    $done = @($script:approvals | Where-Object { $_.Process.HasExited })
    foreach ($a in $done) {
        $lines = $a.Process.StandardOutput.ReadToEnd().Trim()
        $text = switch ($lines) {
            'applied=on' { "自動承認をオンにしました: $($a.Project)（新しい会話から）" }
            'applied=off' { "自動承認をオフにしました: $($a.Project)（新しい会話から）" }
            default { $lines }
        }
        $log.AppendText("$text`r`n")
    }
    $script:approvals = @($script:approvals | Where-Object { $_ -notin $done })
    if (-not $script:approvals) { $approvalTimer.Stop() }
}
function Set-Auto {
    $p = (Get-Project); $mode = if ($auto.Checked) { 'on' } else { 'off' }
    $text = "$p で、AI がコマンドの実行などの前に確認する回数を減らします。`n`n" +
        "危険かどうかは、別の AI が判断します。見落としもあり、確認なしで push や削除が行われることもあります。`n" +
        "対象は Claude Code と GitHub Copilot です。この PC だけの設定で、ほかの人やプロジェクトには影響しません。`n`nオンにしますか？"
    if (($mode -eq 'off' -or (Confirm-Action $text)) -and (Invoke-Action @('set-auto', $p, $mode))) {
        (Get-AutoItem $p).Value = $mode
        $log.AppendText("自動承認の設定を変えました。次に「VS Code で開く」を押すと反映します: $p`r`n")
    }
    Update-Buttons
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
        $others = [int](Get-Value $result 'others')
        if ($others) {
            $text += "`n`nほかに $others 件ありますが、tt-starter の開発環境（.devcontainer）が入っていないか、アーカイブ済みなので、ここには出ません。" +
                "`n`n初めて使うときは、「追加...」の「$service に新しく作る」で新しいプロジェクトを作ってください。"
        }
        Show-Message "$text`n`nほかの人のプロジェクトに参加するには、$how、もう一度開いてください。"
        return
    }
    $v = Show-SelectDialog "$service から選ぶ" 'この PC に追加するプロジェクト' $choices $branchLabel
    if (-not $v -or -not (Test-Name $v[1] -Branch)) { return }
    if (Invoke-Action @('clone-project', $v[0], $service.ToLower())) { Add-Branch ($v[0] -split '/')[-1] $v[1] } else { Update-List }
}
# Shows a long text and lets the user go on or stop.
function Show-TextDialog($title, $message, $text, $label) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = $title; $dialog.Font = $form.Font; $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'; $dialog.MaximizeBox = $false; $dialog.MinimizeBox = $false
    $size = [Windows.Forms.TextRenderer]::MeasureText($message, $dialog.Font, (New-Object Drawing.Size(700, 0)), 'WordBreak')
    $height = [Math]::Min($size.Height + 8, 330)
    [void](New-Control Label $dialog 16 12 708 $height $message)
    $box = New-Control TextBox $dialog 16 ($height + 20) 708 260
    $box.Multiline = $true; $box.ReadOnly = $true; $box.ScrollBars = 'Both'; $box.WordWrap = -not $label; $box.MaxLength = 0
    $box.Font = New-Object Drawing.Font('MS Gothic', 10); $box.Text = $text -replace "`r?`n", "`r`n"; $box.TabIndex = 9
    $y = $height + 292
    if ($label) {
        $ok = New-Control Button $dialog 474 $y 130 32 $label; $ok.DialogResult = 'OK'
        $cancel = New-Control Button $dialog 614 $y 110 32 'やめる'
    } else {
        $copy = New-Control Button $dialog 474 $y 130 32 'コピー'
        $copy.Add_Click({ [Windows.Forms.Clipboard]::SetText($box.Text) })
        $cancel = New-Control Button $dialog 614 $y 110 32 '閉じる'
    }
    $cancel.DialogResult = 'Cancel'; $dialog.CancelButton = $cancel; $dialog.ActiveControl = $cancel
    $dialog.ClientSize = New-Object Drawing.Size(740, ($y + 46))
    $result = $dialog.ShowDialog($form); $dialog.Dispose()
    $result -eq 'OK'
}
# Checks the latest common rules and asks whether to use them. Returns the commit that was
# checked, 'same' when the project already has it, or nothing.
function Get-CheckedRules($service, $repository, $project) {
    $result = Invoke-Action (@('check-rules', $service.ToLower(), $repository) + @($project | Where-Object { $_ }))
    if (-not $result) { return }
    $commit = Get-Value $result 'commit'; $verdict = Get-Value $result 'verdict'
    $head = "取り込み元: $repository`n版: $($commit.Substring(0, 12))"
    if ($verdict -ne 'ok') {
        $text = "共通ルールを取り込みませんでした。`n`n$head`n検査の結果: $(Get-Value $result 'word')"
        $issue = Get-Value $result 'issue'; $lines = Get-Values $result 'finding'
        if ($issue) { $text += "`n`n共通ルールのリポジトリに課題を作って、管理者に知らせました。`n$issue" }
        else {
            $text += "`n`n課題を作れなかったため、管理者にはまだ伝わっていません。下の内容をコピーして、管理者に送ってください。"
            $lines = Get-Values $result 'notice'
        }
        [void](Show-TextDialog '共通ルールの検査' $text ($lines -join "`n")); return
    }
    if ((Get-Value $result 'changed') -eq 'no' -and (Get-Value $result 'modified') -ne 'yes') { return 'same' }
    $text = "検査では、問題は見つかりませんでした。内容を確かめてから取り込んでください。`n`n$head`n検査した AI: $(Get-Value $result 'ai')`n`n$(Get-Value $result 'summary')"
    if ((Get-Value $result 'protected') -eq 'no') {
        $text += "`n`n【注意】このリポジトリの main は保護されていません。変更できる人なら、だれでも確認なしでルールを変えられます。管理者に保護を頼んでください。"
    }
    if ((Get-Value $result 'modified') -eq 'yes') { $text += "`n`n【注意】このプロジェクトの中で、共通ルールが直接直されています。取り込むと、その変更は消えます。" }
    $software = @(Get-Values $result 'tool')
    if ($software) { $text += "`n`n開発環境に入るソフト: " + ($software -join '、') }
    $text += if (Get-Value $result 'changed') { "`n`n今との違い（- は消える行、+ は加わる行）:" } else { "`n`n取り込む内容:" }
    if (Show-TextDialog '共通ルールの確認' $text ((Get-Values $result 'text') -join "`n") '取り込む') { $commit }
}
# The button of the common rules: opens the waiting branch, or adds or updates the rules.
function Set-Rules {
    $p = (Get-Project); $service = Get-Service $p; $state = Get-RulesState $p
    if ($state.Branch) { $branchList.SelectedItem = $state.Branch; Open-Branch; return }
    if ($state.Kind -eq 'used') {
        if (-not $state.Repository) { Show-Message "取り込み元が、この PC で使う $service にありません。`n$($state.Source)" 'Warning'; return }
        $repository = $state.Repository; $what = '更新した'
    } else {
        $found = Invoke-Action @('rules-repositories', $service.ToLower())
        if (-not $found) { return }
        $choices = @(Get-Values $found 'rules')
        if (-not $choices) {
            Show-Message ("$service に、使える共通ルールのリポジトリが見つかりませんでした。`n`n共通ルールは任意です。会社やチームで作る場合は、「追加...」の「$service に新しく作る」で、" +
                "「共通ルールを書くプロジェクトとして作る」を選びます。`nほかの人が作ったものを使うには、そのリポジトリを読む権限が必要です。")
            return
        }
        $v = Show-InputDialog '共通ルールを適用' "$p に、組織の共通ルールを取り込みます。`n内容は、取り込む前に AI に送って検査します。" -lists @{ Label = '共通ルールのリポジトリ'; Items = $choices; Selected = (Get-Value $found 'lastrules') }
        if (-not $v) { return }
        $repository = $v[-1]; $what = '適用した'
    }
    $commit = Get-CheckedRules $service $repository $p
    if ($commit -eq 'same') {
        $script:outdated = @($script:outdated | Where-Object { $_ -ne $p }); Update-List $p
        Show-Message '共通ルールは最新です。'; return
    }
    if ($commit) { Complete-Rules $p (Invoke-Action @('update-rules', $p, $service.ToLower(), $repository, $commit)) $what }
}
function Stop-Rules {
    $p = (Get-Project)
    $text = "$p で、共通ルールを使うのをやめます。`n`n外すためのブランチ stop-common-rules を作ります。main に取り込むまでは、今のままです。`n共通ルールのリポジトリは変わりません。`n`nよいですか？"
    if (Confirm-Action $text) { Complete-Rules $p (Invoke-Action @('stop-rules', $p)) '外した' }
}
# Each change is in its own branch, which still has to go into main.
function Complete-Rules($project, $result, $what) {
    if (-not $result) { Update-List $project; return }
    $branch = Get-Value $result 'branch'
    Update-List $project $branch
    if ((Get-Value $result 'environment') -eq 'old') {
        Show-Message "このプロジェクトの開発環境は、共通ルールのソフトにまだ対応していません。ルールは使えますが、ソフトは入りません。`n`n今回のブランチを main に入れたあとで「開発環境を更新」を押すと、対応させるかを聞きます。" 'Warning'
    }
    if (Confirm-Action ("共通ルールを${what}ブランチを作りました。`n`nブランチ: $branch`n`nVS Code の Tokotachi メニューで「main への取り込みを依頼する」を選び、main に入ると反映されます。`n`n今、VS Code で開きますか？")) { Open-Branch }
}
# Finds the projects whose rules have a newer version. It never updates by itself.
function Show-RulesNews {
    $script:outdated = @(Get-Values (Invoke-Backend @('rules-news') -Quiet) 'outdated')
    foreach ($p in $script:outdated) { $log.AppendText("$p の共通ルールに、新しい版があります。`r`n") }
    # The search also learned what is new in main.
    Update-List (Get-Project) $branchList.SelectedItem
}
function New-Project($service) {
    $result = Invoke-Action @('owners', $service.ToLower())
    if (-not $result) { return }
    $owners = @(Get-Values $result 'owner')
    $group = if ($service -eq 'GitLab') { 'グループ' } else { '組織' }
    $noRules = '使わない'; $ownRules = '共通ルールを書くプロジェクトとして作る'; $lastRules = ''
    $rulesChoices = [ordered]@{}
    foreach ($name in Get-Values $result 'rules') { $rulesChoices["使う: $name"] = $name }
    if (Get-Value $result 'lastrules') { $lastRules = "使う: $(Get-Value $result 'lastrules')" }
    $which = if ($service -eq 'GitLab') { 'Maintainer 以上のグループ' } else { '作成できる組織' }
    $v = Show-InputDialog '新しく作る' "ひな形から、新しい $service リポジトリを作ります。`nすでにあるプロジェクトに参加する場合は「$service から選ぶ」を使ってください。" 'プロジェクト名（例: zabbix-monitor）', $branchLabel -lists @(
        @{ Label = "作成先（自分のアカウントか、$which）"; Items = $owners }
        @{ Label = '共通ルール（任意。会社やチームの決まりを AI に守らせるとき）'; Items = @($noRules) + $rulesChoices.Keys + $ownRules; Selected = $lastRules }
    )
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
    $rulesArguments = @()
    if ($v[3] -eq $ownRules) {
        $rulesArguments = @('common-rules')
        $question += "`n`n組織の共通ルールを書くためのプロジェクトにします。書き方は、できたフォルダーの COMMON-RULES.md にあります。"
    } elseif ($v[3] -ne $noRules) {
        $repository = $rulesChoices[$v[3]]
        $log.AppendText("先に、共通ルールを AI に送って検査します: $repository`r`n")
        $commit = Get-CheckedRules $service $repository
        if ($commit) { $rulesArguments = 'use', $repository, $commit; $question += "`n`n共通ルール: $repository" }
        else { $question += "`n`n【注意】共通ルールは取り込みません。あとから「適用する...」で追加できます。" }
    }
    if (-not (Confirm-Action $question)) { return }
    if (Invoke-Action (@('create-project', $v[0], $service.ToLower(), $v[2]) + $rulesArguments)) { Add-Branch $v[0] $v[1] } else { Update-List }
}

# Shows what would be lost. The name must be typed when anything exists only on this PC.
function Confirm-Delete($name, $check, $summary, [switch]$AlwaysType) {
    $dirty = [int](Get-Value $check 'dirty'); $unpushed = [int](Get-Value $check 'unpushed'); $stash = [int](Get-Value $check 'stash')
    $notes = [int](Get-Value $check 'notes'); $matters = [int](Get-Value $check 'matters')
    $offline = (Get-Value $check 'fetched') -eq 'no'
    $risky = $offline -or ($dirty + $unpushed + $stash + $notes + $matters) -gt 0
    $text = "$summary`n先に、この作業を開いている VS Code を閉じてください。`n"
    if ($risky) {
        $text += "`n【注意】この PC にしかない次の作業は、元に戻せません。`n・コミットしていないファイル: $dirty 件`n・push していないコミット: $unpushed 件"
        if ($offline) { $text += "`n　（GitHub や GitLab の最新の状態を調べられませんでした。push 済みでも、向こうで消えている場合があります）" }
        if ($stash) { $text += "`n・stash: $stash 件" }
        if ($notes) { $text += "`n・AI が書いた、未整理の知識メモ: $notes 件" }
        if ($matters) { $text += "`n・AI が書いた、未整理の「後で決めること」: $matters 件" }
        if ($notes + $matters) {
            $text += "`n`nメモを残すには、削除をやめて、VS Code の Tokotachi メニューで`n「知識メモを整理してコミットする」を選びます。"
        }
    } else { $text += "`n未コミット、未 push の作業と、未整理の知識メモは、見つかりませんでした。" }
    if (-not $risky -and -not $AlwaysType) { return Confirm-Action "$text`n`n削除しますか？" }
    $typed = Show-InputDialog '削除の確認' $text "削除するには「$name」と入力してください"
    if (-not $typed) { return $false }
    if ($typed[0] -cne $name) { Show-Message '名前が一致しないため、削除しませんでした。'; return $false }
    $true
}
function Remove-Branch {
    $p = (Get-Project); $b = $branchList.SelectedItem
    $check = Invoke-Action @('check-branch', $p, $b)
    $current = Get-Value $check 'current'
    $what = "$p のブランチ $b と作業フォルダを、PC から削除します。"
    if ($current) { $what = "$p の作業フォルダ $b を、PC から削除します。`n今、この中で開かれているのは、別のブランチ「$current」です。このブランチも消えます。" }
    if ($check -and (Confirm-Delete $b $check "$what`n$(Get-Service $p) に push 済みのブランチは残ります。")) {
        [void](Invoke-Action @('delete-branch', $p, $b, (Get-Value $check 'head'))); Update-List $p
    }
}
function Remove-Project {
    $p = (Get-Project)
    $check = Invoke-Action @('check-project', $p)
    if ($check -and (Confirm-Delete $p $check "$p のフォルダ、全ブランチ、コンテナを、PC から削除します。`n.env など git の対象外のファイルも消えます。`n$(Get-Service $p) のリポジトリは残ります。" -AlwaysType)) {
        [void](Invoke-Action @('delete-project', $p)); Update-List
    }
}
# Asks whether to bring the environment of the project up to date with tt-starter. Returns true
# when that was chosen: the change is in a branch then, so there is nothing to recreate yet.
function Update-Environment($p, $check) {
    $conflicts = @(Get-Values $check 'conflict'); $arguments = @()
    $text = "$p の開発環境の定義に、新しい版があります。取り込みますか？`n`n取り込む内容は、新しいブランチに入ります。main に入れたあとで、もう一度「開発環境を更新」を押すと反映されます。`nこのプロジェクトで独自に直したところは残します。"
    if ($conflicts) {
        $arguments = @('replace')
        $text += "`n`n【注意】次のファイルは、独自の変更と新しい版が同じ場所を直しています。tt-starter の内容に置き換えるため、独自の変更は消えます。main に入れる前に、ブランチで確かめてください。`n・" + ($conflicts -join "`n・")
    }
    if (Get-Value $check 'leaving') { $text += "`n`n【注意】新しい版には Python が入っていません。Python を使うときは、先に Python を書いた共通ルールを適用してください。" }
    $text += "`n`n「いいえ」を押すと、取り込まずに、今の main で開発環境を作り直します。"
    if (-not (Confirm-Action $text)) { return $false }
    $result = Invoke-Action (@('update-environment', $p) + $arguments)
    if (-not $result) { Update-List $p; return $true }
    $branch = Get-Value $result 'branch'
    Update-List $p $branch
    if (Confirm-Action "開発環境を新しくするブランチを作りました。`n`nブランチ: $branch`n`nVS Code の Tokotachi メニューで「main への取り込みを依頼する」を選び、main に入れてください。そのあとで、もう一度「開発環境を更新」を押すと反映されます。`n`n今、VS Code で開きますか？") { Open-Branch }
    $true
}
# Pulls main and recreates the container with the latest settings.
function Update-Project {
    $p = (Get-Project); $b = $branchList.SelectedItem
    $text = "$p の開発環境を最新にします。`n`n・$(Get-Service $p) の main を取り込みます`n・コンテナを作り直します`n`n" +
        "先に、$p を開いている VS Code をすべて閉じてください。動作中の Claude Code やターミナルは終了します。`n`n" +
        "ファイル、ブランチ、ログイン、コンテナ内の Docker のデータは残ります。コンテナに手作業で追加したツールは消えます。`n`n更新しますか？"
    if (-not (Confirm-Action $text)) { return }
    $check = Invoke-Action @('check-environment', $p)
    if (-not $check) { return }
    if ((Get-Value $check 'environment') -eq 'old' -and (Update-Environment $p $check)) { return }
    if (Get-Value $check 'pending') { $log.AppendText("開発環境の新しい版は、ブランチ $(Get-Value $check 'pending') にあります。main に入れてから、もう一度更新してください。`r`n") }
    if (-not (Invoke-Action @('update-project', $p))) { return }
    Update-List $p $b
    if ((Get-RulesState $p).Kind -eq 'used') { Show-RulesNews }
    if ($b) { Open-Branch } else { Show-Message '更新しました。次に開くときに、新しいコンテナを作ります。' }
}
# On GitHub, goes through the login page, because a private repository shows only "404" to a browser
# that is not logged in. GitLab asks for the login by itself.
function Open-Web {
    $url = ($script:items | Where-Object { $_.Kind -eq 'project' -and $_.Project -eq (Get-Project) }).Value
    if ($url -like 'https://github.com/*') {
        Start-Process ('https://github.com/login?return_to=' + [Uri]::EscapeDataString(([Uri]$url).AbsolutePath))
    } elseif ((Get-Service (Get-Project)) -eq 'GitLab') { Start-Process $url }
    else { Show-Message "GitHub や、この PC に設定した GitLab のプロジェクトではありません。" 'Warning' }
}
function New-DesktopShortcut {
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) "$appTitle.lnk"))
    if ($embeddedFiles.Count) { $link.TargetPath = $env:TT_LAUNCHER } else {
        $link.TargetPath = "$env:SystemRoot\System32\conhost.exe"
        $link.Arguments = "powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptDir\open-project.ps1`""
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
    $form.ClientSize = '640,604'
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
    # Unlike the window of VS Code, this command does not use the certificates of Windows.
    $file = Join-Path $scriptDir 'windows-ca.crt'
    if (-not $env:NODE_EXTRA_CA_CERTS -and (Test-Path $file)) { $env:NODE_EXTRA_CA_CERTS = $file }
    $cli = Join-Path (Split-Path (Get-CodePath)) 'bin\code.cmd'
    Invoke-Hidden 'cmd.exe' "/d /c `"`"$cli`" $arguments 2>&1`""
}
function Install-Extensions([string[]]$missing) {
    if (-not (Confirm-Action ("VS Code に次の拡張機能を入れます。よいですか？`n`n" + ($missing -join "`n")))) { return }
    $result = Invoke-Code (($missing | ForEach-Object { "--install-extension $_" }) -join ' ')
    if ($result.Code -ne 0 -and "$($result.Lines)" -match 'certificate') {
        Show-Message ("会社などのネットワークの証明書を確認できず、拡張機能を入れられませんでした。`n`n" +
            "VS Code を開き、左の「拡張機能」で次の名前を検索して、手で入れてください。`n`n" + ($missing -join "`n")) 'Error'
    }
    elseif ($result.Code -ne 0) { Show-Message ("拡張機能を入れられませんでした。`n`n" + (($result.Lines | Select-Object -Last 6) -join "`n")) 'Error' }
}

function Install-Certificates {
    if (-not (Confirm-Action ("Windows に入っている会社の証明書を、Ubuntu にも入れます。`n`n" +
        "・Ubuntu の管理者（root）として書き込みます。`n・そのあと Docker を再起動するので、動いている開発環境は止まります。VS Code の作業を保存してから進めてください。`n`nよいですか？"))) { return }
    $result = Invoke-Backend @('install-certs') -Root
    if ($result.Code -ne 0) { Show-Message ("証明書を入れられませんでした。`n`n" + (($result.Lines | Select-Object -Last 4) -join "`n")) 'Error'; return }
    [void](Invoke-Backend @('wait-docker') -Quiet)
}

$wslConfig = Join-Path $env:USERPROFILE '.wslconfig'
# Latin-1 keeps every byte of the other lines, whatever encoding the file has.
$latin1 = [Text.Encoding]::GetEncoding(28591)
function Read-WslConfig { if (Test-Path $wslConfig) { [IO.File]::ReadAllText($wslConfig, $latin1) } else { '' } }
function Get-NetworkingMode($text) {
    $section = ''; $mode = ''
    foreach ($line in $text -split "`r?`n") {
        if ($line -match '^(?:\u00EF\u00BB\u00BF)?\s*\[(.+?)\]') { $section = $Matches[1].Trim() }
        elseif ($section -eq 'wsl2' -and $line -match '^\s*networkingMode\s*=\s*([^\s#]*)') { $mode = $Matches[1] }
    }
    $mode
}
# Changes only this one setting. An empty mode removes it, which means the default (NAT).
function Set-NetworkingMode($text, $mode) {
    $section = ''; $done = -not $mode
    $lines = @(foreach ($line in $(if ($text) { $text -split "`r?`n" })) {
        if ($line -match '^(?:\u00EF\u00BB\u00BF)?\s*\[(.+?)\]') { $section = $Matches[1].Trim() }
        elseif ($section -eq 'wsl2' -and $line -match '^\s*networkingMode\s*=') { continue }
        $line
        if (-not $done -and $section -eq 'wsl2') { "networkingMode=$mode"; $done = $true }
    })
    if (-not $done) {
        while ($lines -and -not $lines[-1].Trim()) { $lines = @($lines | Select-Object -SkipLast 1) }
        $lines += '[wsl2]', "networkingMode=$mode", ''
    }
    $lines -join "`r`n"
}
function Set-WslNetwork {
    $text = Read-WslConfig; $mode = Get-NetworkingMode $text
    if ($text.Contains([string][char]0)) { Show-Message "$wslConfig の文字コードに対応していません。メモ帳で開き、UTF-8 で保存し直してください。" 'Warning'; return }
    $isProxy = $mode -in 'virtioproxy', 'consomme'
    $next = if ($isProxy) { '' } else { 'virtioproxy' }
    $question = if ($isProxy) {
        "Ubuntu のネットワークは、すでに会社のネットワーク向けの設定（$mode）です。`n`n" +
        "それでもつながらないときは、Windows のターミナルで「wsl --update」を試すか、会社のネットワークの担当者に相談してください。`n`n元の設定（NAT）に戻しますか？"
    } else {
        "Ubuntu の通信を、Windows を通す方式（networkingMode=virtioproxy）に変えます。会社のネットワークや VPN で Ubuntu だけがつながらないときに使います。" +
        $(if ($mode) { "`n今の設定（$mode）は置き換わります。" }) + "`n`n先に、Windows のブラウザーではつながることを確かめてください。`n`n変えますか？"
    }
    if (-not (Confirm-Action ($question + "`n`n※ この PC の WSL 全体の設定です。WSL を再起動するので、Ubuntu と動いている開発環境はすべて止まります。VS Code の作業を保存してから進めてください。"))) { return }
    try {
        if (Test-Path $wslConfig) { Copy-Item $wslConfig "$wslConfig.tokotachi-backup" -Force }
        [IO.File]::WriteAllText($wslConfig, (Set-NetworkingMode $text $next), $latin1)
    } catch { Show-Message "$wslConfig を書き換えられませんでした。`n`n$($_.Exception.Message)" 'Error'; return }
    $result = Invoke-Hidden 'wsl.exe' '--shutdown'
    if ($result.Code -ne 0) { Show-Message '設定は変えましたが、WSL を再起動できませんでした。PC を再起動してください。' 'Warning'; return }
    [void](Invoke-Backend @('wait-docker') -Quiet)
}

# Returns the setup items in order. State is ok, ng, wait (a previous item comes first),
# opt (not needed) or either (one of the items with this state is enough).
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

    $network = Get-Value $check 'network'; $certs = Get-Value $check 'certs'
    if ($network -eq 'ok') {
        $mode = Get-NetworkingMode (Read-WslConfig)
        New-SetupItem 'Ubuntu のネットワーク' 'ok' ('つながります' + $(if ($mode) { "（$mode）" })) '設定を変える' { Set-WslNetwork }
    } elseif ($network) {
        $blocked = @($network -split ' ')
        $detail = if ($certs) { "$($blocked[0]) などにつながりません" } else { 'つながりません' }
        New-SetupItem 'Ubuntu のネットワーク' 'ng' $detail '直す' { Set-WslNetwork }
    } else { New-SetupItem 'Ubuntu のネットワーク' 'wait' 'Ubuntu の準備のあとに確認します' }
    switch ("$certs") {
        'ok' { New-SetupItem '会社の証明書' 'ok' '問題ありません' }
        'missing' { New-SetupItem '会社の証明書' 'ng' 'Ubuntu に入っていません' '入れる' { Install-Certificates } }
        'unavailable' {
            New-SetupItem '会社の証明書' 'ng' 'Windows に見つかりません' '対処を見る' {
                Show-Message ("通信を検査している会社の証明書が、Windows に見つかりません。`n`n会社のネットワークの担当者に、通信の検査に使うルート証明書を Windows に入れてもらってください。" +
                    "そのあとランチャーを開き直すと、ここから Ubuntu に入れられます。") 'Warning'
            }
        }
        default { New-SetupItem '会社の証明書' 'wait' 'ネットワークのあとに確認します' }
    }

    $script:dockerState = $docker
    switch ("$docker") {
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
        else { New-SetupItem 'GitHub へのログイン' 'either' 'GitHub か GitLab の一方でよい' 'ログイン' { Start-GitHubLogin } }
        if ($lab) {
            $note = if (Get-Value $check 'gitlabmode') { '（証明書を無視）' }
            New-SetupItem 'GitLab へのログイン' 'ok' "$lab$note" '設定を変える' { Start-GitLabLogin }
        } elseif ($script:gitlab) {
            $reason = Get-Value $check 'gitlaberror'
            $detail = if ($reason -match '接続') { '接続できません' } elseif ($reason -match '証明書') { '証明書を確認できません' } else { 'ログインを確認できません' }
            New-SetupItem 'GitLab へのログイン' $(if ($hub) { 'ng' } else { 'either' }) $detail '設定を変える' { Start-GitLabLogin }
        } elseif ($hub) { New-SetupItem 'GitLab へのログイン' 'opt' '使う場合だけ' '設定' { Start-GitLabLogin } }
        else { New-SetupItem 'GitLab へのログイン' 'either' 'GitHub か GitLab の一方でよい' '設定' { Start-GitLabLogin } }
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
    $dialog.Text = 'セットアップ確認'; $dialog.Font = $form.Font; $dialog.StartPosition = 'CenterParent'; $dialog.ClientSize = '640,486'
    $dialog.FormBorderStyle = 'FixedDialog'; $dialog.MaximizeBox = $false; $dialog.MinimizeBox = $false
    $summary = New-Control Label $dialog 16 14 608 24
    $panel = New-Control Panel $dialog 0 48 640 378
    $script:setupStatus = New-Control Label $dialog 16 434 350 44
    $again = New-Control Button $dialog 374 438 130 32 'もう一度確認'
    $close = New-Control Button $dialog 514 438 110 32 '閉じる'; $close.DialogResult = 'Cancel'
    $dialog.CancelButton = $close
    $update = {
        $summary.Text = '確認しています...'; $panel.Controls.Clear()
        $again.Enabled = $false; $close.Enabled = $false; $dialog.Refresh()
        $list = @(Get-SetupItems); $y = 0
        foreach ($item in $list) {
            $mark = New-Control Label $panel 16 ($y + 6) 76 24 @{ ok = '✓ OK'; ng = '× 必要'; either = '× どちらか'; wait = '－ 未確認'; opt = '－ 任意' }[$item.State]
            $mark.ForeColor = @{ ok = 'DarkGreen'; ng = 'Firebrick'; either = 'Firebrick'; wait = 'DimGray'; opt = 'DimGray' }[$item.State]
            [void](New-Control Label $panel 92 ($y + 6) 160 24 $item.Name)
            [void](New-Control Label $panel 256 ($y + 6) 250 24 $item.Detail)
            if ($item.Fix) {
                $button = New-Control Button $panel 514 $y 110 32 $item.Label
                $button.Tag = $item.Fix
                $button.Add_Click({ $panel.Enabled = $false; try { & $this.Tag } finally { $panel.Enabled = $true }; & $update })
            }
            $y += 42
        }
        $left = @($list | Where-Object State -notin 'ok', 'opt', 'either').Count + [int]($list.State -contains 'either')
        $summary.Text = if ($left) { "あと $left 項目です。上から順に進めてください。" } else { '準備は完了しています。' }
        $again.Enabled = $true; $close.Enabled = $true
    }
    $again.Add_Click({ & $update })
    $dialog.Add_Shown({ & $update })
    $dialog.Add_FormClosing({ if ($script:busy) { $_.Cancel = $true } })
    [void]$dialog.ShowDialog($form); $script:setupStatus = $null; $dialog.Dispose()
    if (Get-Distro) { Update-List }
}

$projectList.Add_AfterSelect({ if (-not $script:filling) { Update-Branches } })
$projectList.Add_AfterCollapse({ $script:closed += $_.Node.Name })
$projectList.Add_AfterExpand({ $name = $_.Node.Name; $script:closed = @($script:closed | Where-Object { $_ -ne $name }) })
$branchList.FormattingEnabled = $true
$branchList.Add_Format({ if ("$(Get-Project)/$($_.ListItem)" -in $script:merged) { $_.Value = "$($_.ListItem)（マージ済み）" } })
$branchList.Add_SelectedIndexChanged({ Update-Buttons })
$branchList.Add_DoubleClick({ Open-Branch })
$open.Add_Click({ Open-Branch })
$addMenu = New-Object Windows.Forms.ContextMenuStrip
$addMenu.Font = $form.Font
$addMenu.Items.Add('GitHub から選ぶ（すでにあるプロジェクト）...').Add_Click({ Add-RemoteProject 'GitHub' })
$addMenu.Items.Add('GitHub に新しく作る...').Add_Click({ New-Project 'GitHub' })
[void]$addMenu.Items.Add('-')
$addMenu.Items.Add('GitLab から選ぶ（すでにあるプロジェクト）...').Add_Click({ Add-RemoteProject 'GitLab' })
$addMenu.Items.Add('GitLab に新しく作る...').Add_Click({ New-Project 'GitLab' })
$addProject.Add_Click({ $addMenu.Show($addProject, 0, $addProject.Height) })
$addBranch.Add_Click({
    $v = Show-InputDialog 'ブランチを追加' "$(Get-Project) の最新の main から作ります。" 'ブランチ名（例: zabbix-notify、feat/notify）'
    if ($v -and (Test-Name $v[0] -Branch)) { Add-Branch (Get-Project) $v[0] }
})
$deleteBranch.Add_Click({ Remove-Branch })
$deleteProject.Add_Click({ Remove-Project })
$updateProject.Add_Click({ Update-Project })
$auto.Add_Click({ Set-Auto })
$approvalTimer.Add_Tick({ Show-Approvals })
$rulesMain.Add_Click({ Set-Rules })
$rulesStop.Add_Click({ Stop-Rules })
$openWeb.Add_Click({ Open-Web })
$setup.Add_Click({ Show-Setup })
$shortcut.Add_Click({ New-DesktopShortcut })
$versionTimer.Add_Tick({ Show-NewVersion })
$newVersion.Add_LinkClicked({ Get-NewVersion })
# Coming back from VS Code. The timer lets the window finish its activation first.
$returnTimer = New-Object Windows.Forms.Timer; $returnTimer.Interval = 300
$returnTimer.Add_Tick({ $returnTimer.Stop(); if ($form.CanFocus -and -not $script:busy) { Remove-MergedBranches -Quiet } })
$form.Add_Activated({ if ($script:lookForMerged -and -not $script:busy -and $script:mergedWatch.Elapsed.TotalSeconds -gt 30) { $returnTimer.Start() } })
$refresh.Add_Click({ Update-List; Remove-MergedBranches; Show-RulesNews })
$form.Add_Shown({ Start-VersionCheck; if (Get-Distro) { Update-List; Remove-MergedBranches; Show-RulesNews } else { Update-Buttons; Show-Setup } })
$form.Add_FormClosing({ if ($script:busy) { $_.Cancel = $true; Show-Message '処理が終わるまでお待ちください。' } })

# Dot-source this file to test the functions without showing the window.
if ($MyInvocation.InvocationName -ne '.') { [void]$form.ShowDialog() }
