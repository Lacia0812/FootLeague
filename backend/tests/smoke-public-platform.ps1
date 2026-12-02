$ErrorActionPreference = 'Stop'
# Paths are relative to this script; data is created in an isolated database.
& node (Join-Path $PSScriptRoot 'public-platform.mjs')
if ($LASTEXITCODE -ne 0) { throw 'Public platform regression failed. See backend/tests/.artifacts.' }
