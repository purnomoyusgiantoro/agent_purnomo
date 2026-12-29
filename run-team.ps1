[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Idea = "",

    [string]$TargetDir = "",

    [string]$AgentCmd = $(if ($env:AGENT_CMD) { $env:AGENT_CMD } else { "agy" }),

    [ValidateRange(1, 20)]
    [int]$MaxRetries = 3,

    [ValidateSet("phase1", "phase2", "phase3", "phase4", "phase5")]
    [string]$ResumeFrom = "phase1",

    [ValidateSet("none", "ask", "preview", "production")]
    [string]$DeployVercel = "none",

    [string]$VercelProject = "",

    [string]$VercelTeam = "",

    [ValidateSet("auto", "arg", "stdin")]
    [string]$PromptMode = "auto",

    [string]$BrainstormFile = "",

    [string]$StyleRef = "",

    [switch]$PauseAfterDesign,

    [switch]$VisualCritic,

    [switch]$AllowIncompleteTasks,

    [switch]$NoGit
)

$ErrorActionPreference = "Stop"
$LogDir = ".agent/logs"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

if ($ResumeFrom -eq "phase5" -and $DeployVercel -eq "none") {
    $DeployVercel = "ask"
}

if ($ResumeFrom -eq "phase1" -and [string]::IsNullOrWhiteSpace($Idea) -and [string]::IsNullOrWhiteSpace($BrainstormFile)) {
    Write-Error "Project idea or -BrainstormFile is required when starting from phase1. Example: .\run-team.ps1 -Idea 'Build a personal finance tracker'"
    exit 1
}

$ResolvedBrainstormFile = ""
if (-not [string]::IsNullOrWhiteSpace($BrainstormFile)) {
    if (-not (Test-Path $BrainstormFile)) {
        Write-Error "FATAL: -BrainstormFile not found: $BrainstormFile"
        exit 1
    }
    $ResolvedBrainstormFile = (Resolve-Path $BrainstormFile).Path
}

$ResolvedStyleRef = ""
if (-not [string]::IsNullOrWhiteSpace($StyleRef)) {
    if (-not (Test-Path $StyleRef)) {
        Write-Error "FATAL: -StyleRef not found: $StyleRef"
        exit 1
    }
    $ResolvedStyleRef = (Resolve-Path $StyleRef).Path
}

function Ensure-GitIgnore {
    param([string]$GitIgnorePath = ".gitignore")
    $required = @(
        ".agent/logs/",
        ".env",
        ".env.*",
        "!.env.example",
        "node_modules/",
        "__pycache__/",
        "*.py[cod]",
        ".venv/",
        "venv/",
        "dist/",
        "build/",
        ".pytest_cache/",
        "coverage/",
        "*.db",
        "*.sqlite",
        "*.sqlite3"
    )
    $existing = @()
    if (Test-Path $GitIgnorePath) {
        $existing = Get-Content -Path $GitIgnorePath -Encoding UTF8 | ForEach-Object { $_.Trim() }
    }
    $missing = $required | Where-Object { $existing -notcontains $_ }
    if ($missing.Count -gt 0) {
        if (-not (Test-Path $GitIgnorePath)) {
            Set-Content -Path $GitIgnorePath -Value "# Added automatically by agent_purnomo safety guard" -Encoding UTF8
        } else {
            Add-Content -Path $GitIgnorePath -Value "`n# Added automatically by agent_purnomo safety guard" -Encoding UTF8
        }
        foreach ($item in $missing) {
            Add-Content -Path $GitIgnorePath -Value $item -Encoding UTF8
        }
    }
}

$OriginalLocation = Get-Location
try {
    if (-not [string]::IsNullOrWhiteSpace($TargetDir)) {
        $templateRoot = if (Test-Path ".agent/roles") { (Get-Location).Path } else { $ScriptDir }
        New-Item -ItemType Directory -Force -Path "$TargetDir/.agent/roles" | Out-Null
        New-Item -ItemType Directory -Force -Path "$TargetDir/.agent/workflows" | Out-Null
        New-Item -ItemType Directory -Force -Path "$TargetDir/.agent/prompts" | Out-Null

        foreach ($sub in @("roles", "workflows", "prompts")) {
            $srcDir = Join-Path $templateRoot ".agent/$sub"
            $dstDir = Join-Path $TargetDir ".agent/$sub"
            if (Test-Path $srcDir) {
                Get-ChildItem -Path $srcDir -File | ForEach-Object {
                    $dstFile = Join-Path $dstDir $_.Name
                    if (-not (Test-Path $dstFile)) {
                        Copy-Item $_.FullName $dstFile
                    }
                }
            }
        }
        $srcGi = Join-Path $templateRoot ".gitignore"
        $dstGi = Join-Path $TargetDir ".gitignore"
        if ((Test-Path $srcGi) -and -not (Test-Path $dstGi)) {
            Copy-Item $srcGi $dstGi
        }
        Set-Location $TargetDir
        Ensure-GitIgnore -GitIgnorePath ".gitignore"
    }

    if ($ResumeFrom -ne "phase5") {
        $RoleFiles = @(
            ".agent/roles/pm.md",
            ".agent/roles/uiux.md",
            ".agent/roles/programmer.md",
            ".agent/roles/qc.md"
        )
        foreach ($rf in $RoleFiles) {
            if (-not (Test-Path $rf) -or (Get-Item $rf).Length -eq 0) {
                Write-Error "FATAL: Missing or empty role file: $rf"
                exit 1
            }
        }
    }

    $resolvedCmd = Get-Command $AgentCmd -ErrorAction SilentlyContinue
    if (-not $resolvedCmd) {
        Write-Error "FATAL: CLI command '$AgentCmd' not found in PATH."
        exit 1
    }

    New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

    if (-not [string]::IsNullOrWhiteSpace($ResolvedBrainstormFile)) {
        $dstBrainstorm = Join-Path (Get-Location).Path "BRAINSTORM_SUMMARY.md"
        if ($ResolvedBrainstormFile -ne $dstBrainstorm) {
            Copy-Item -Force $ResolvedBrainstormFile $dstBrainstorm
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($ResolvedStyleRef)) {
        New-Item -ItemType Directory -Force -Path "design" | Out-Null
        $ext = [System.IO.Path]::GetExtension($ResolvedStyleRef).ToLowerInvariant()
        if ($ext -eq ".md") {
            $dstStyle = Join-Path (Get-Location).Path "design/STYLE_REFERENCE.md"
        } else {
            if ([string]::IsNullOrWhiteSpace($ext)) { $ext = ".png" }
            $dstStyle = Join-Path (Get-Location).Path "design/reference-image$ext"
        }
        if ($ResolvedStyleRef -ne $dstStyle) {
            Copy-Item -Force $ResolvedStyleRef $dstStyle
        }
    }

    function Assert-NonEmptyArtifacts {
        param(
            [string]$PhaseName,
            [string[]]$Paths
        )
        foreach ($p in $Paths) {
            if (-not (Test-Path $p) -or (Get-Item $p).Length -eq 0) {
                throw "FATAL: Gate failed after $PhaseName - '$p' is missing or empty."
            }
        }
    }

    function Invoke-GitCheckpoint {
        param([string]$Message)
        if ($NoGit -or -not (Get-Command git -ErrorAction SilentlyContinue)) {
            return
        }
        Ensure-GitIgnore -GitIgnorePath ".gitignore"
        if (-not (Test-Path ".git")) {
            git init -q
        }
        git add -A
        $staged = git diff --cached --name-only
        if ($staged) {
            $authorName = if ($env:GIT_AUTHOR_NAME) { $env:GIT_AUTHOR_NAME } else { "agent-purnomo" }
            $authorEmail = if ($env:GIT_AUTHOR_EMAIL) { $env:GIT_AUTHOR_EMAIL } else { "agent-purnomo@local" }
            git -c user.name="$authorName" -c user.email="$authorEmail" commit -q -m "checkpoint: $Message"
        }
    }

    function Test-QaPass {
        if (-not (Test-Path "QA_REPORT.md") -or (Get-Item "QA_REPORT.md").Length -eq 0) {
            return $false
        }
        $nonEmpty = @(Get-Content -Path "QA_REPORT.md" -Encoding UTF8 | Where-Object { $_.Trim() -ne "" })
        if ($nonEmpty.Count -eq 0) {
            return $false
        }
        $lastLine = ($nonEmpty[-1]).Trim()
        return ($lastLine -eq "STATUS: PASS")
    }

    function Test-VisualPass {
        if (-not (Test-Path "VISUAL_AUDIT.md") -or (Get-Item "VISUAL_AUDIT.md").Length -eq 0) {
            return $false
        }
        $nonEmpty = @(Get-Content -Path "VISUAL_AUDIT.md" -Encoding UTF8 | Where-Object { $_.Trim() -ne "" })
        if ($nonEmpty.Count -eq 0) {
            return $false
        }
        $lastLine = ($nonEmpty[-1]).Trim()
        return ($lastLine -eq "STATUS: PASS")
    }

    function Test-DeployPass {
        if (-not (Test-Path "DEPLOY_REPORT.md") -or (Get-Item "DEPLOY_REPORT.md").Length -eq 0) {
            return $false
        }
        $nonEmpty = @(Get-Content -Path "DEPLOY_REPORT.md" -Encoding UTF8 | Where-Object { $_.Trim() -ne "" })
        if ($nonEmpty.Count -eq 0) {
            return $false
        }
        $lastLine = ($nonEmpty[-1]).Trim()
        return ($lastLine -eq "STATUS: DEPLOYED")
    }

    function Invoke-DeployPhase {
        if (-not (Test-QaPass)) {
            throw "FATAL: Phase 5 Vercel deploy blocked - ./QA_REPORT.md is missing or does not end with STATUS: PASS."
        }
        $target = $DeployVercel
        if ($target -eq "ask") {
            $choice = Read-Host "Deploy to Vercel? [p]review / [P]roduction / [s]kip (default: skip)"
            if ($choice -eq "p" -or $choice -eq "preview") {
                $target = "preview"
            } elseif ($choice -eq "P" -or $choice -eq "prod" -or $choice -eq "production") {
                $target = "production"
            } else {
                $target = "none"
            }
        }
        if ($target -eq "none") {
            Write-Host "=== [SKIP] Phase 5 Vercel deployment skipped by user. ===" -ForegroundColor Yellow
            return $true
        }
        $deployerFile = ".agent/roles/deployer.md"
        if (-not (Test-Path $deployerFile) -or (Get-Item $deployerFile).Length -eq 0) {
            throw "FATAL: Missing or empty role file for deployer: $deployerFile"
        }
        if (Test-Path "DEPLOY_REPORT.md") {
            Move-Item -Force "DEPLOY_REPORT.md" "$LogDir/DEPLOY_REPORT.before.md"
        }
        Write-Host "=== [PHASE 5] Release Engineer -> Vercel Deploy ($target) ===" -ForegroundColor Cyan
        $depRole = Get-Content -Raw -Encoding UTF8 $deployerFile
        $depParts = @(
            $depRole,
            "",
            "Read ./QA_REPORT.md, ./PRD.md, ./TASKS.md, .env.example (if present), and project config files.",
            "Deploy target: $target (use vercel MCP; omit target for preview, set target to production for production)."
        )
        if (-not [string]::IsNullOrWhiteSpace($VercelProject)) {
            $depParts += "Vercel project name/ID: $VercelProject"
        }
        if (-not [string]::IsNullOrWhiteSpace($VercelTeam)) {
            $depParts += "Vercel team ID/slug: $VercelTeam"
        }
        $depParts += "Do not modify source code or specs. Write ./DEPLOY_REPORT.md ending strictly with STATUS: DEPLOYED or STATUS: FAILED."
        $depPrompt = $depParts -join "`n"
        Invoke-AgentStep -LogFile "$LogDir/phase5_deploy.log" -PromptText $depPrompt
        Assert-NonEmptyArtifacts -PhaseName "Phase 5 (Vercel $target)" -Paths @("DEPLOY_REPORT.md")
        Copy-Item -Force "DEPLOY_REPORT.md" "$LogDir/DEPLOY_REPORT.md"
        Invoke-GitCheckpoint -Message "phase-5-vercel-$target"
        if (Test-DeployPass) {
            Write-Host "=== [SUCCESS] Vercel $target deployment completed! See ./DEPLOY_REPORT.md ===" -ForegroundColor Green
            return $true
        }
        Write-Host "=== [FAIL] Vercel $target deployment failed. See ./DEPLOY_REPORT.md and $LogDir/phase5_deploy.log ===" -ForegroundColor Red
        return $false
    }

    function Get-UncheckedTasks {
        if (-not (Test-Path "TASKS.md")) {
            return @()
        }
        return @(Get-Content -Path "TASKS.md" -Encoding UTF8 | Where-Object { $_ -match '^\s*-\s*\[\s\]\s+' })
    }

    function Get-TotalCriteriaCount {
        if (-not (Test-Path "TASKS.md")) {
            return 0
        }
        return @(Get-Content -Path "TASKS.md" -Encoding UTF8 | Where-Object { $_ -match '^\s*-\s*\[[ xX]\]\s+' }).Count
    }

    function Capture-FrozenSpecs {
        Copy-Item -Force "PRD.md" "$LogDir/PRD.frozen.md"
        Copy-Item -Force "DESIGN_SPEC.md" "$LogDir/DESIGN_SPEC.frozen.md"
        Copy-Item -Force "TASKS.md" "$LogDir/TASKS.frozen.md"
        $snap = @{
            PrdHash = (Get-FileHash "PRD.md" -Algorithm SHA256).Hash
            DesignHash = (Get-FileHash "DESIGN_SPEC.md" -Algorithm SHA256).Hash
            StyleRefHash = $null
            TokensHash = $null
            IaHash = $null
            MockupHash = $null
            TotalCriteria = Get-TotalCriteriaCount
        }
        if (Test-Path "design/STYLE_REFERENCE.md") {
            Copy-Item -Force "design/STYLE_REFERENCE.md" "$LogDir/STYLE_REFERENCE.frozen.md"
            $snap.StyleRefHash = (Get-FileHash "design/STYLE_REFERENCE.md" -Algorithm SHA256).Hash
        }
        if (Test-Path "design/tokens.json") {
            Copy-Item -Force "design/tokens.json" "$LogDir/tokens.frozen.json"
            $snap.TokensHash = (Get-FileHash "design/tokens.json" -Algorithm SHA256).Hash
        }
        if (Test-Path "design/IA_BLUEPRINT.md") {
            Copy-Item -Force "design/IA_BLUEPRINT.md" "$LogDir/IA_BLUEPRINT.frozen.md"
            $snap.IaHash = (Get-FileHash "design/IA_BLUEPRINT.md" -Algorithm SHA256).Hash
        }
        if (Test-Path "design/mockup.figcraft") {
            Copy-Item -Force "design/mockup.figcraft" "$LogDir/mockup.frozen.figcraft"
            $snap.MockupHash = (Get-FileHash "design/mockup.figcraft" -Algorithm SHA256).Hash
        }
        return $snap
    }

    function Enforce-SpecIntegrity {
        param([hashtable]$Snapshot)
        if (-not (Test-Path "PRD.md") -or (Get-FileHash "PRD.md" -Algorithm SHA256).Hash -ne $Snapshot.PrdHash) {
            Write-Host "=== [SECURITY/INTEGRITY WARN] Restoring tampered PRD.md to frozen Phase-1 snapshot ===" -ForegroundColor Yellow
            Copy-Item -Force "$LogDir/PRD.frozen.md" "PRD.md"
        }
        if (-not (Test-Path "DESIGN_SPEC.md") -or (Get-FileHash "DESIGN_SPEC.md" -Algorithm SHA256).Hash -ne $Snapshot.DesignHash) {
            Write-Host "=== [SECURITY/INTEGRITY WARN] Restoring tampered DESIGN_SPEC.md to frozen Phase-2 snapshot ===" -ForegroundColor Yellow
            Copy-Item -Force "$LogDir/DESIGN_SPEC.frozen.md" "DESIGN_SPEC.md"
        }
        if ($Snapshot.StyleRefHash -ne $null) {
            if (-not (Test-Path "design/STYLE_REFERENCE.md") -or (Get-FileHash "design/STYLE_REFERENCE.md" -Algorithm SHA256).Hash -ne $Snapshot.StyleRefHash) {
                Write-Host "=== [SECURITY/INTEGRITY WARN] Restoring tampered design/STYLE_REFERENCE.md to frozen snapshot ===" -ForegroundColor Yellow
                New-Item -ItemType Directory -Force -Path "design" | Out-Null
                Copy-Item -Force "$LogDir/STYLE_REFERENCE.frozen.md" "design/STYLE_REFERENCE.md"
            }
        }
        if ($Snapshot.TokensHash -ne $null) {
            if (-not (Test-Path "design/tokens.json") -or (Get-FileHash "design/tokens.json" -Algorithm SHA256).Hash -ne $Snapshot.TokensHash) {
                Write-Host "=== [SECURITY/INTEGRITY WARN] Restoring tampered design/tokens.json to frozen snapshot ===" -ForegroundColor Yellow
                New-Item -ItemType Directory -Force -Path "design" | Out-Null
                Copy-Item -Force "$LogDir/tokens.frozen.json" "design/tokens.json"
            }
        }
        if ($Snapshot.IaHash -ne $null) {
            if (-not (Test-Path "design/IA_BLUEPRINT.md") -or (Get-FileHash "design/IA_BLUEPRINT.md" -Algorithm SHA256).Hash -ne $Snapshot.IaHash) {
                Write-Host "=== [SECURITY/INTEGRITY WARN] Restoring tampered design/IA_BLUEPRINT.md to frozen snapshot ===" -ForegroundColor Yellow
                New-Item -ItemType Directory -Force -Path "design" | Out-Null
                Copy-Item -Force "$LogDir/IA_BLUEPRINT.frozen.md" "design/IA_BLUEPRINT.md"
            }
        }
        if ($Snapshot.MockupHash -ne $null) {
            if (-not (Test-Path "design/mockup.figcraft") -or (Get-FileHash "design/mockup.figcraft" -Algorithm SHA256).Hash -ne $Snapshot.MockupHash) {
                Write-Host "=== [SECURITY/INTEGRITY WARN] Restoring tampered design/mockup.figcraft to frozen snapshot ===" -ForegroundColor Yellow
                New-Item -ItemType Directory -Force -Path "design" | Out-Null
                Copy-Item -Force "$LogDir/mockup.frozen.figcraft" "design/mockup.figcraft"
            }
        }
        $curCount = Get-TotalCriteriaCount
        if ($curCount -lt $Snapshot.TotalCriteria) {
            Write-Host "=== [SECURITY/INTEGRITY WARN] Criteria count dropped ($curCount < $($Snapshot.TotalCriteria)) in TASKS.md! Restoring frozen TASKS.md ===" -ForegroundColor Yellow
            Copy-Item -Force "$LogDir/TASKS.frozen.md" "TASKS.md"
        }
    }

    function Build-ProgrammerPrompt {
        param([int]$Iteration)
        $progRole = Get-Content -Raw -Encoding UTF8 ".agent/roles/programmer.md"
        $base = "$progRole`n`nRead ./PRD.md, ./TASKS.md, ./DESIGN_SPEC.md, ./design/STYLE_REFERENCE.md (if present), ./design/mockup.figcraft / ./design/mockup-preview.png (if present), and ./QA_REPORT.md (if present). Implement pending tasks or fix logged bugs, match the style tokens and FigCraft mockup faithfully without modifying them, update verified checkboxes in ./TASKS.md, and verify build/typecheck in terminal."
        if ($Iteration -le 1 -and -not (Test-Path "QA_REPORT.md")) {
            return $base
        }
        $sections = @()
        if (Test-Path "QA_REPORT.md") {
            $bugs = @(Get-Content -Path "QA_REPORT.md" -Encoding UTF8 | Where-Object { $_ -match '(^### BUG-|CRITICAL|MAJOR)' } | Select-Object -First 25)
            if ($bugs.Count -gt 0) {
                $sections += "ACTIVE QA DEFECTS TO FIX FIRST:`n" + ($bugs -join "`n")
            }
        }
        $unchecked = @(Get-UncheckedTasks | Select-Object -First 25)
        if ($unchecked.Count -gt 0) {
            $sections += "REMAINING UNCHECKED TASKS:`n" + ($unchecked -join "`n")
        }
        if ($sections.Count -eq 0) {
            return $base
        }
        return "$base`n`n=== FOCUSED RETRY CONTEXT (ITERATION $Iteration) ===`n" + ($sections -join "`n`n")
    }

    function Invoke-AgentStep {
        param(
            [string]$LogFile,
            [string]$PromptText
        )
        $adapterKey = [System.IO.Path]::GetFileNameWithoutExtension($AgentCmd).ToLowerInvariant()
        [string[]]$adapterArgs = @(switch ($adapterKey) {
            "agy"    { "--dangerously-skip-permissions" }
            "claude" { "--dangerously-skip-permissions" }
            "gemini" { "--yolo" }
            "codex"  { "--full-auto" }
            default  { }
        })

        $effectiveMode = $PromptMode
        $isBatchWrapper = $resolvedCmd.Source -match '\.(cmd|bat)$'
        if ($effectiveMode -eq "auto") {
            if ($PromptText.Length -gt 8000 -or $PromptText.Contains('"') -or ($isBatchWrapper -and $PromptText.Contains("`n")) -or $adapterKey -eq "codex") {
                $effectiveMode = "stdin"
            } else {
                $effectiveMode = "arg"
            }
        }

        $prevPref = $ErrorActionPreference
        $prevOutputEncoding = $OutputEncoding
        $ErrorActionPreference = "Continue"
        $OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        try {
            if ($effectiveMode -eq "stdin") {
                if ($adapterKey -eq "gemini") {
                    $PromptText | & $resolvedCmd.Source @adapterArgs '-p=' 2>&1 | Tee-Object -FilePath $LogFile
                } elseif ($adapterKey -eq "claude") {
                    $PromptText | & $resolvedCmd.Source @adapterArgs -p 2>&1 | Tee-Object -FilePath $LogFile
                } else {
                    $PromptText | & $resolvedCmd.Source @adapterArgs 2>&1 | Tee-Object -FilePath $LogFile
                }
            } else {
                if ($adapterKey -eq "codex") {
                    & $resolvedCmd.Source @adapterArgs $PromptText 2>&1 | Tee-Object -FilePath $LogFile
                } else {
                    & $resolvedCmd.Source @adapterArgs -p $PromptText 2>&1 | Tee-Object -FilePath $LogFile
                }
            }
            $exitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevPref
            $OutputEncoding = $prevOutputEncoding
        }
        if ($exitCode -ne 0) {
            throw "Agent command '$AgentCmd' exited with code $exitCode. See $LogFile"
        }
        $logBody = Get-Content -Raw -Encoding UTF8 $LogFile -ErrorAction SilentlyContinue
        if ($logBody -match '(insufficient_quota|invalid_api_key|exceeded your current quota|(?m)^\s*(Error|FATAL|Exception):\s*(RateLimitError|AuthenticationError|QuotaExceeded))') {
            throw "FATAL: Detected silent fatal CLI/API error in $LogFile"
        }
    }

    if ($ResumeFrom -eq "phase5") {
        $deployOk = Invoke-DeployPhase
        if ($deployOk) { exit 0 } else { exit 1 }
    }

    if ($ResumeFrom -eq "phase1") {
        Write-Host "=== [PHASE 1] Project Manager -> PRD.md & TASKS.md ===" -ForegroundColor Cyan
        $pmRole = Get-Content -Raw -Encoding UTF8 ".agent/roles/pm.md"
        $pmExtra = ""
        if (Test-Path "BRAINSTORM_SUMMARY.md") {
            $pmExtra += "`n`nRead approved Stage 0 decisions from ./BRAINSTORM_SUMMARY.md first."
        }
        if (Test-Path "design/STYLE_REFERENCE.md") {
            $pmExtra += "`nAlign UI scope and tone notes with ./design/STYLE_REFERENCE.md."
        }
        $ideaBody = if ([string]::IsNullOrWhiteSpace($Idea)) { "(Follow the approved specification in ./BRAINSTORM_SUMMARY.md)" } else { $Idea }
        $pmPrompt = "$pmRole$pmExtra`n`nUSER REQUEST:`n$ideaBody"
        Invoke-AgentStep -LogFile "$LogDir/phase1.log" -PromptText $pmPrompt
        Assert-NonEmptyArtifacts -PhaseName "Phase 1" -Paths @("PRD.md", "TASKS.md")
        Invoke-GitCheckpoint -Message "phase-1-prd-and-tasks"
    }

    if ($ResumeFrom -in @("phase1", "phase2")) {
        Assert-NonEmptyArtifacts -PhaseName "Phase 2 precondition" -Paths @("PRD.md", "TASKS.md")
        Write-Host "=== [PHASE 2] UI/UX Designer -> FigCraft Mockup & DESIGN_SPEC.md ===" -ForegroundColor Cyan
        $uiuxRole = Get-Content -Raw -Encoding UTF8 ".agent/roles/uiux.md"
        $uiuxParts = @("Read ./PRD.md and ./TASKS.md from the current directory.")
        if (Test-Path "BRAINSTORM_SUMMARY.md") {
            $uiuxParts += "Also read ./BRAINSTORM_SUMMARY.md for approved UX context."
        }
        if (Test-Path "design/STYLE_REFERENCE.md") {
            $uiuxParts += "Clone visual style DNA faithfully from ./design/STYLE_REFERENCE.md."
        }
        $refImg = Get-ChildItem -Path "design" -Filter "reference-image.*" -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($refImg) {
            if (Test-Path "design/STYLE_REFERENCE.md") {
                $uiuxParts += "Primary reference image is at ./design/$($refImg.Name)."
            } else {
                $uiuxParts += "First extract visual style DNA from ./design/$($refImg.Name) using ./.agent/prompts/universal-style-clone.md into ./design/STYLE_REFERENCE.md."
            }
        }
        $uiuxParts += "For UI projects, design the visual mockup in FigCraft first (./design/mockup.figcraft and ./design/mockup-preview.png via FigCraft MCP or figcraft-cli; set fill: 'none' on transparent wrappers and verify with screenshot + design.audit), then generate ./DESIGN_SPEC.md."
        $uiuxPrompt = "$uiuxRole`n`n" + ($uiuxParts -join " ")
        Invoke-AgentStep -LogFile "$LogDir/phase2.log" -PromptText $uiuxPrompt
        Assert-NonEmptyArtifacts -PhaseName "Phase 2" -Paths @("DESIGN_SPEC.md")
        Invoke-GitCheckpoint -Message "phase-2-design-spec"

        if ($PauseAfterDesign) {
            Write-Host "=== [PAUSED AFTER DESIGN] User Approval Gate ===" -ForegroundColor Yellow
            Write-Host "Review ./design/mockup-preview.png (or ./design/mockup.figcraft) and ./DESIGN_SPEC.md."
            Write-Host "To approve and continue to Programmer & QC, run with: -ResumeFrom phase3"
            exit 0
        }
    }

    Assert-NonEmptyArtifacts -PhaseName "Phase 3 precondition" -Paths @("PRD.md", "TASKS.md", "DESIGN_SPEC.md")
    $specSnapshot = Capture-FrozenSpecs

    for ($i = 1; $i -le $MaxRetries; $i++) {
        if ($i -eq 1 -and $ResumeFrom -eq "phase4") {
            Write-Host "=== [SKIP] Resuming directly at Phase 4 (Iteration $i/$MaxRetries) ===" -ForegroundColor Yellow
        } else {
            Write-Host "=== [PHASE 3 - Iteration $i/$MaxRetries] Programmer -> Implementation & Build ===" -ForegroundColor Cyan
            $progPrompt = Build-ProgrammerPrompt -Iteration $i
            Invoke-AgentStep -LogFile "$LogDir/phase3_iter$i.log" -PromptText $progPrompt
            Enforce-SpecIntegrity -Snapshot $specSnapshot
            Invoke-GitCheckpoint -Message "phase-3-iter-$i"
        }

        if (Test-Path "QA_REPORT.md") {
            Move-Item -Force "QA_REPORT.md" "$LogDir/QA_REPORT.before-iter$i.md"
        }

        Write-Host "=== [PHASE 4 - Iteration $i/$MaxRetries] QC Tester -> Automated Test & Audit ===" -ForegroundColor Cyan
        $qcRole = Get-Content -Raw -Encoding UTF8 ".agent/roles/qc.md"
        $qcPrompt = "$qcRole`n`nRead ./PRD.md, ./TASKS.md, ./DESIGN_SPEC.md, ./design/STYLE_REFERENCE.md (if present), and ./design/mockup-preview.png (if present). Write and run automated tests safely in terminal (no hanging servers or leaked ports), then write a fresh ./QA_REPORT.md ending with STATUS: PASS or STATUS: FAIL."
        Invoke-AgentStep -LogFile "$LogDir/phase4_iter$i.log" -PromptText $qcPrompt
        Assert-NonEmptyArtifacts -PhaseName "Phase 4 (Iteration $i)" -Paths @("QA_REPORT.md")

        $qaOk = Test-QaPass
        if ($qaOk) {
            $unchecked = Get-UncheckedTasks
            if ($unchecked.Count -gt 0 -and -not $AllowIncompleteTasks) {
                Write-Host "=== [WARN] QA_REPORT.md returned STATUS: PASS, but $($unchecked.Count) unchecked item(s) remain in TASKS.md! ===" -ForegroundColor Yellow
                $nl = [Environment]::NewLine
                $failMsg = "${nl}## Backlog Completion Gate Failure${nl}- **Severity:** ``MAJOR``${nl}- **Detail:** $($unchecked.Count) unchecked acceptance criteria remain in ``./TASKS.md``.${nl}${nl}STATUS: FAIL"
                Add-Content -Path "QA_REPORT.md" -Encoding UTF8 -Value $failMsg
                $qaOk = $false
            }
        }

        Copy-Item -Force "QA_REPORT.md" "$LogDir/QA_REPORT.iter$i.md"
        Invoke-GitCheckpoint -Message "phase-4-iter-$i"

        if ($qaOk -and $VisualCritic) {
            $vcFile = ".agent/roles/visual-critic.md"
            if (-not (Test-Path $vcFile) -or (Get-Item $vcFile).Length -eq 0) {
                throw "FATAL: Missing or empty role file for visual-critic: $vcFile"
            }
            if (Test-Path "VISUAL_AUDIT.md") {
                Move-Item -Force "VISUAL_AUDIT.md" "$LogDir/VISUAL_AUDIT.before-iter$i.md"
            }
            Write-Host "=== [PHASE 4B - Iteration $i/$MaxRetries] Visual Critic -> Multimodal Studio Audit ===" -ForegroundColor Cyan
            $vcRole = Get-Content -Raw -Encoding UTF8 $vcFile
            $vcPrompt = "$vcRole`n`nRead ./design/STYLE_REFERENCE.md, ./design/tokens.json, ./design/IA_BLUEPRINT.md, ./DESIGN_SPEC.md, and inspect real rendered screenshots across 1440x900, 1024x768, and 390x844 (all shipped themes). Score against the 100-point rubric (>= 88 & 0 P0 to PASS) and write a fresh ./VISUAL_AUDIT.md ending strictly with STATUS: PASS or STATUS: FAIL."
            Invoke-AgentStep -LogFile "$LogDir/phase4b_visual_iter$i.log" -PromptText $vcPrompt
            Assert-NonEmptyArtifacts -PhaseName "Phase 4B Visual Critic (Iteration $i)" -Paths @("VISUAL_AUDIT.md")
            Copy-Item -Force "VISUAL_AUDIT.md" "$LogDir/VISUAL_AUDIT.iter$i.md"
            Invoke-GitCheckpoint -Message "phase-4b-visual-iter-$i"
            if (-not (Test-VisualPass)) {
                Write-Host "=== [FAIL] Visual Critic reported STATUS: FAIL on iteration $i. Routing back to Programmer... ===" -ForegroundColor Yellow
                $qaOk = $false
            }
        }

        if ($qaOk) {
            Write-Host "=== [SUCCESS] Passed QC, Spec Integrity, and Backlog Gate on iteration $i! ===" -ForegroundColor Green
            if ($DeployVercel -ne "none") {
                $deployOk = Invoke-DeployPhase
                if ($deployOk) { exit 0 } else { exit 1 }
            }
            exit 0
        }

        Write-Host "=== [FAIL] Defects or unfinished tasks remain on iteration $i. Routing back to Programmer... ===" -ForegroundColor Yellow
    }

    Write-Host "=== [STOP] Reached max retries ($MaxRetries). Inspect QA_REPORT.md and $LogDir/ for remaining defects. ===" -ForegroundColor Red
    exit 1
} finally {
    Set-Location $OriginalLocation
}
