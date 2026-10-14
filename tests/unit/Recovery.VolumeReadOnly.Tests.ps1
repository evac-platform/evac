#Requires -Version 5.1
Describe 'Mounted EFI volume read-only assessment' {
 BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Storage/Recovery.Storage.psd1') -Force }
 BeforeEach {
  Mock Invoke-RecoveryPartitionQuery -ModuleName Recovery.Storage {
   [pscustomobject]@{DiskNumber=7;PartitionNumber=1;Guid='{11111111-1111-1111-1111-111111111111}';GptType='{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}';Size=256MB;Offset=1MB;IsReadOnly=$null}
  }
  Mock Invoke-RecoveryVolumeQuery -ModuleName Recovery.Storage {
   [pscustomobject]@{Path='\\?\Volume{22222222-2222-2222-2222-222222222222}\';FileSystem='FAT32'}
  }
 }
 It 'uses native mounted-volume flags without writing for a known result' -ForEach @(@{Value=$false},@{Value=$true}) {
  Mock Invoke-RecoveryVolumeReadOnlyQuery -ModuleName Recovery.Storage -MockWith { $Value }.GetNewClosure()
  $p=Get-RecoveryPartition
  $p.IsReadOnly | Should -Be $Value
  $p.ReadOnlyAssessmentSource | Should -Be 'NativeVolumeFlags'
  Should -Invoke Invoke-RecoveryVolumeReadOnlyQuery -ModuleName Recovery.Storage -Times 1 -ParameterFilter { $VolumePath -eq '\\?\Volume{22222222-2222-2222-2222-222222222222}\' }
 }
 It 'preserves unknown state when native querying fails' {
  Mock Invoke-RecoveryVolumeReadOnlyQuery -ModuleName Recovery.Storage { $null }
  $p=Get-RecoveryPartition
  $p.IsReadOnly | Should -BeNullOrEmpty
  $p.ReadOnlyAssessmentSource | Should -Be 'Unknown'
 }
 It 'preserves a native partition flag without invoking fallback' {
  Mock Invoke-RecoveryPartitionQuery -ModuleName Recovery.Storage { [pscustomobject]@{Size=256MB;IsReadOnly=$true} }
  Mock Invoke-RecoveryVolumeReadOnlyQuery -ModuleName Recovery.Storage { throw 'must not run' }
  $p=Get-RecoveryPartition
  $p.IsReadOnly | Should -BeTrue
  $p.ReadOnlyAssessmentSource | Should -Be 'NativePartition'
  Should -Invoke Invoke-RecoveryVolumeReadOnlyQuery -ModuleName Recovery.Storage -Times 0
 }
 It 'does not query an arbitrary filesystem path' {
  InModuleScope Recovery.Storage {
   Invoke-RecoveryVolumeReadOnlyQuery -VolumePath 'C:\arbitrary' | Should -BeNullOrEmpty
  }
 }
}
