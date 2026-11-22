# Static checks: every script parses, and known PowerShell traps never come back.
# Compatible with Pester 4 and 5.

Describe 'Script files' {
  BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    $files = @(Get-ChildItem -LiteralPath $root -Recurse -Filter '*.ps1' | Where-Object { $_.FullName -notmatch '[\\/]tests[\\/]' })
    function Get-Ast([string]$Path) {
      $tokens = $null; $errors = $null
      $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
      return @{ Ast = $ast; Errors = $errors }
    }
  }

  It 'finds the scripts' {
    $files.Count | Should -BeGreaterThan 10
  }

  It 'all parse without syntax errors' {
    $bad = foreach ($f in $files) {
      $r = Get-Ast $f.FullName
      if ($r.Errors.Count -gt 0) { "$($f.Name): $($r.Errors[0].Message) (line $($r.Errors[0].Extent.StartLineNumber))" }
    }
    ($bad -join '; ') | Should -BeNullOrEmpty
  }

  It 'are plain ASCII (Windows PowerShell 5.1 misreads BOM-less UTF-8)' {
    $bad = foreach ($f in $files) {
      $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
      $start = if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { 3 } else { 0 }
      for ($i = $start; $i -lt $bytes.Length; $i++) { if ($bytes[$i] -gt 127) { $f.Name; break } }
    }
    ($bad -join ', ') | Should -BeNullOrEmpty
  }

  It 'never assign to read-only automatic variables like $pid' {
    $readOnly = @('pid', 'host', 'input', 'args', 'error', 'true', 'false', 'null', 'psitem', 'this', 'myinvocation', 'home', 'psscriptroot', 'profile', 'pshome', 'matches', 'event', 'sender')
    $bad = foreach ($f in $files) {
      $ast = (Get-Ast $f.FullName).Ast
      $assignments = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)
      foreach ($a in $assignments) {
        $left = $a.Left
        if ($left -is [System.Management.Automation.Language.ConvertExpressionAst]) { $left = $left.Child }
        if ($left -is [System.Management.Automation.Language.VariableExpressionAst] -and $readOnly -contains $left.VariablePath.UserPath.ToLowerInvariant()) {
          "$($f.Name):$($a.Extent.StartLineNumber) assigns `$$($left.VariablePath.UserPath)"
        }
      }
    }
    ($bad -join '; ') | Should -BeNullOrEmpty
  }

  It 'avoid PowerShell 6+ only syntax (scripts must run on Windows PowerShell 5.1)' {
    $bad = foreach ($f in $files) {
      $ast = (Get-Ast $f.FullName).Ast
      $cmds = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in @('Measure-Object', 'measure') }, $true)
      foreach ($c in $cmds) {
        if (@($c.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.ScriptBlockExpressionAst] }).Count -gt 0) {
          "$($f.Name):$($c.Extent.StartLineNumber) Measure-Object with a script block"
        }
      }
      # Match by type name: these AST types don't exist in 5.1, so [type] literals would throw there.
      $ops = $ast.FindAll({ param($n) $n.GetType().Name -in @('TernaryExpressionAst', 'PipelineChainAst') }, $true)
      foreach ($o in $ops) { "$($f.Name):$($o.Extent.StartLineNumber) ternary or && / || operator" }
    }
    ($bad -join '; ') | Should -BeNullOrEmpty
  }

  It 'never use a bare break inside a switch that sits in a loop (it only exits the switch)' {
    $bad = foreach ($f in $files) {
      $ast = (Get-Ast $f.FullName).Ast
      $switches = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.SwitchStatementAst] }, $true)
      foreach ($sw in $switches) {
        $inLoop = $false
        $p = $sw.Parent
        while ($p) {
          if ($p -is [System.Management.Automation.Language.LoopStatementAst]) { $inLoop = $true; break }
          if ($p -is [System.Management.Automation.Language.FunctionDefinitionAst] -or $p -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { break }
          $p = $p.Parent
        }
        if (-not $inLoop) { continue }
        $breaks = $sw.FindAll({ param($n) $n -is [System.Management.Automation.Language.BreakStatementAst] -and -not $n.Label }, $true)
        foreach ($b in $breaks) { "$($f.Name):$($b.Extent.StartLineNumber)" }
      }
    }
    ($bad -join '; ') | Should -BeNullOrEmpty
  }
}

Describe 'Config files' {
  BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    $targets = Get-Content -LiteralPath (Join-Path $root 'config/targets.json') -Raw | ConvertFrom-Json
    $presets = (Get-Content -LiteralPath (Join-Path $root 'config/presets.json') -Raw | ConvertFrom-Json).presets
  }

  It 'targets.json has targets and resolvers' {
    @($targets.targets).Count | Should -BeGreaterThan 5
    @($targets.dnsResolvers).Count | Should -BeGreaterThan 2
  }

  It 'every target has a known service group' {
    $bad = @($targets.targets | Where-Object { $_.ServiceGroup -notin @('Gaming', 'Streaming', 'General', 'Downloads/CDN') })
    $bad.Count | Should -Be 0
  }

  It 'presets have unique ids, a source and at least one target' {
    $ids = @($presets | ForEach-Object Id)
    ($ids | Select-Object -Unique).Count | Should -Be $ids.Count
    foreach ($p in $presets) {
      [string]$p.Game | Should -Not -BeNullOrEmpty
      [string]$p.Region | Should -Not -BeNullOrEmpty
      [string]$p.Source | Should -Not -BeNullOrEmpty
      @($p.Targets).Count | Should -BeGreaterThan 0
    }
  }

  It 'contains no private or personal addresses' {
    $text = (Get-Content -LiteralPath (Join-Path $root 'config/targets.json') -Raw) + (Get-Content -LiteralPath (Join-Path $root 'config/presets.json') -Raw)
    $text | Should -Not -Match '(?<![\d.])(10\.\d+|192\.168|172\.(1[6-9]|2\d|3[01]))\.\d+\.\d+'
  }
}
