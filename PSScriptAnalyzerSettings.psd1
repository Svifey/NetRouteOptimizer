@{
  # This is an interactive console tool: Write-Host is intentional, and setting
  # changes are confirmed with an explicit YES prompt instead of ShouldProcess.
  ExcludeRules = @(
    'PSAvoidUsingWriteHost',
    'PSUseShouldProcessForStateChangingFunctions',
    'PSUseSingularNouns',
    'PSAvoidUsingEmptyCatchBlock',
    'PSUseDeclaredVarsMoreThanAssignments'
  )
}
