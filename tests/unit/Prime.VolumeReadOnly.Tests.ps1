#Requires -Version 5.1
Describe 'Mounted EFI volume read-only assessment' {
 BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Storage/Prime.Storage.psd1') -Force }
 BeforeEach {
  Mock Invoke-PrimePartitionQuery -ModuleName Prime.Storage {
   [pscustomobject]@{DiskNumber=7;PartitionNumber=1;Guid='{11111111-1111-1111-1111-111111111111}';GptType='{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}';Size=256MB;Offset=1MB;IsReadOnly=$null}
  }
  Mock Invoke-PrimeVolumeQuery -ModuleName Prime.Storage {
   [pscustomobject]@{Path='\\?\Volume{22222222-2222-2222-2222-222222222222}\';FileSystem='FAT32'}
  }
 }
 It 'uses native mounted-volume flags without writing for a known result' -ForEach @(@{Value=$false},@{Value=$true}) {
  Mock Invoke-PrimeVolumeReadOnlyQuery -ModuleName Prime.Storage -MockWith { $Value }.GetNewClosure()
  $p=Get-PrimePartition
  $p.IsReadOnly | Should -Be $Value
  $p.ReadOnlyAssessmentSource | Should -Be 'NativeVolumeFlags'
  Should -Invoke Invoke-PrimeVolumeReadOnlyQuery -ModuleName Prime.Storage -Times 1 -ParameterFilter { $VolumePath -eq '\\?\Volume{22222222-2222-2222-2222-222222222222}\' }
 }
 It 'preserves unknown state when native querying fails' {
  Mock Invoke-PrimeVolumeReadOnlyQuery -ModuleName Prime.Storage { $null }
  $p=Get-PrimePartition
  $p.IsReadOnly | Should -BeNullOrEmpty
  $p.ReadOnlyAssessmentSource | Should -Be 'Unknown'
 }
 It 'preserves a native partition flag without invoking fallback' {
  Mock Invoke-PrimePartitionQuery -ModuleName Prime.Storage { [pscustomobject]@{Size=256MB;IsReadOnly=$true} }
  Mock Invoke-PrimeVolumeReadOnlyQuery -ModuleName Prime.Storage { throw 'must not run' }
  $p=Get-PrimePartition
  $p.IsReadOnly | Should -BeTrue
  $p.ReadOnlyAssessmentSource | Should -Be 'NativePartition'
  Should -Invoke Invoke-PrimeVolumeReadOnlyQuery -ModuleName Prime.Storage -Times 0
 }
 It 'does not query an arbitrary filesystem path' {
  InModuleScope Prime.Storage {
   Invoke-PrimeVolumeReadOnlyQuery -VolumePath 'C:\arbitrary' | Should -BeNullOrEmpty
  }
 }
}
