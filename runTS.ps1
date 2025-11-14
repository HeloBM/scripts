# Script parameters:
#   TS_PATH: The complete path to the base directory containing all ts-4kst repositories (e.g., 'C:\projects\').
#   EOL: The name of the EOL correction script in the ts-4kst-dev-services directory (e.g., 'fix-eol.sh').
#   PULL: If specified, updates the repositories using 'git pull' and attempts to 'git checkout dev'.
param(
    [Parameter(Mandatory=$true)]
    [ValidateNotNullOrEmpty()]
    [string]$TS_PATH,

    [Parameter(Mandatory=$true)]
    [ValidateNotNullOrEmpty()]
    [string]$EOL,

    [switch]$PULL
)

# --- Configuration & Path Definitions ---

$RepoPrefix = "ts-4kst-"
$Repos = @{
    DevServices   = "dev-services"
    API           = "api"
    FrontEnd      = "front-end"
    DatasetParser = "dataset-parser"
    MLPipeline    = "ml-pipeline"
    PostPipeline  = "post-pipeline-parser"
}

$BasePath = [System.IO.Path]::GetFullPath((Join-Path -Path $TS_PATH -ChildPath $null))

$RepoPaths = @{}
foreach ($key in $Repos.Keys) {
    $RepoPaths[$key] = Join-Path -Path $BasePath -ChildPath "$RepoPrefix$($Repos[$key])"
}

$DEV_PATH = $RepoPaths.DevServices
$API_PATH = $RepoPaths.API
$FRONT_PATH = $RepoPaths.FrontEnd
$DS_PATH = $RepoPaths.DatasetParser
$ML_PATH = $RepoPaths.MLPipeline
$POST_PATH = $RepoPaths.PostPipeline

$EOL_SCRIPT = Join-Path -Path $DEV_PATH -ChildPath $EOL

$GitBashExe = "C:\Program Files\Git\git-bash.exe"

# --- Repository Update Logic (Git) ---
if ($PULL) {
    Write-Host "`n=====> Updating ts-4kst repositories (PULL flag is ON)`n" -ForegroundColor Green

    foreach ($RepoName in $RepoPaths.Keys) {
        $PATH = $RepoPaths.$RepoName
        
        Write-Host "--- $($RepoName) ---"

        if (-not (Test-Path -Path $PATH -PathType Container)) {
            Write-Warning "Repository directory not found: $PATH. Skipping."
            continue
        }

        Push-Location $PATH
        Write-Host "Current Directory: $(Get-Location)"

        if ($RepoName -ne "DevServices") {
            try {
                git checkout dev
            } catch {
                Write-Warning "Failed to checkout 'dev' branch in ${RepoName}: $($_.Exception.Message)"
            }
        }
        
        try {
            git pull
        } catch {
            Write-Error "Git pull failed in ${RepoName}: $($_.Exception.Message)"
        }
        
        $SHARED_PATH = Join-Path -Path $PATH -ChildPath "src\shared"
        if (Test-Path $SHARED_PATH -PathType Container) {
            Push-Location $SHARED_PATH
            Write-Host "Updating shared module: $(Get-Location)"
            
            try {
                git checkout dev
                git pull
            } catch {
                Write-Warning "Failed to update shared module in $RepoName."
            }
            
            Pop-Location
        }

        Pop-Location
        Write-Host ""
    }

    Write-Host "--------------------------------------------------`n=====> Repository Updates Complete.`n" -ForegroundColor Green
} else {
    Write-Host "`n=====> Skipping repository updates (PULL flag is OFF)`n" -ForegroundColor Yellow
}

# --- Running Commands (EOL, npm, and Docker) ---

Write-Host "=====> Running setup and service commands... `n" -ForegroundColor Cyan

# 1. Start Docker
Write-Host "Starting Docker (if not running)..."
Start-Process docker

# 2. EOL Correction Script
Push-Location $DEV_PATH
Write-Host "`n--- EOL Correction ---"
if (Test-Path -Path $EOL_SCRIPT -PathType Leaf) {
    Write-Host "Executing EOL correction script: $($EOL_SCRIPT)"
    . $EOL_SCRIPT
} else {
    Write-Warning "!!!!! No EOL script found at: $($EOL_SCRIPT). Skipping."
}
Pop-Location

# --- Service Startup / Docker Builds ---
Write-Host "`n--- Service Setup ---"

$GitBashArgs = @{
    FilePath = $GitBashExe
    NoNewWindow = $false
}

function Invoke-PowerShellCommand {
    param(
        [Parameter(Mandatory=$true)]
        [string]$Path,
        [Parameter(Mandatory=$true)]
        [string]$Command
    )
    Write-Host "Entering $Path and running: $Command"
    Push-Location $Path
    Start-Process -FilePath powershell.exe -ArgumentList "-NoExit -Command `"$Command`""
    Pop-Location
}

# 3. ts-4kst-dev-services: Start DB Docker Compose
Invoke-PowerShellCommand -Path $DEV_PATH -Command "docker compose -f compose.db.yml up --build"

# 4. ts-4kst-api: npm install, build, migrate/seed, and dev run
$API_Command = "-c `"npm i; npm run build; npm run migrate-db && npm run seed-db; npm run dev`""
Write-Host "Entering $API_PATH and running: $API_Command"
Push-Location $API_PATH
Start-Process @GitBashArgs -ArgumentList $API_Command
Pop-Location

# 5. ts-4kst-front-end: npm install and dev run
$FRONT_Command = "-c `"npm i; npm run dev`""
Write-Host "Entering $FRONT_PATH and running: $FRONT_Command"
Push-Location $FRONT_PATH
Start-Process @GitBashArgs -ArgumentList $FRONT_Command
Pop-Location

# 6. ts-4kst-dataset-parser: Docker Build
Invoke-PowerShellCommand -Path $DS_PATH -Command "docker build -f Dockerfile.dev -t parser-serverless:latest ."

# 7. ts-4kst-ml-pipeline: Docker Build and npm install/dev
Invoke-PowerShellCommand -Path $ML_PATH -Command "docker build -f Dockerfile.cloud.dev -t cloud-pipeline-workflow:latest ."

$ML_Command = "-c `"npm i; npm run dev`""
Write-Host "Entering $ML_PATH and running: $ML_Command"
Push-Location $ML_PATH
Start-Process @GitBashArgs -ArgumentList $ML_Command
Pop-Location

# 8. ts-4kst-post-pipeline-parser: Docker Build
Invoke-PowerShellCommand -Path $POST_PATH -Command "docker build -f Dockerfile.dev -t post-pipeline:latest ."

Write-Host "`nReturning to base path: $($BasePath)"
Set-Location $BasePath

Write-Host "`n--------------------------------------------------`n=====> All Commands Initiated. Complete!`n" -ForegroundColor Green