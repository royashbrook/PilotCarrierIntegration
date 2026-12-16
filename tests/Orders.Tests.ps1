Import-Module "$PSScriptRoot/../PilotCarrierIntegration/PilotCarrierIntegration.psd1" -Force

InModuleScope PilotCarrierIntegration {
BeforeAll {
  $fixtures = Join-Path $PSScriptRoot 'fixtures'
  $script:cfg = Get-Content (Join-Path $fixtures 'order-settings.json') -Raw | ConvertFrom-Json
  $script:rawOrder = (Get-Content (Join-Path $fixtures 'pilot-order.json') -Raw | ConvertFrom-Json)[0]
  $script:references = [pscustomobject]@{
    locations = @{ '55979' = (Get-Content (Join-Path $fixtures 'pilot-location.json') -Raw | ConvertFrom-Json)[0] }
    terminals = @{ '14673' = (Get-Content (Join-Path $fixtures 'pilot-terminal.json') -Raw | ConvertFrom-Json)[0] }
    contracts = @{ '10180' = (Get-Content (Join-Path $fixtures 'pilot-contract.json') -Raw | ConvertFrom-Json)[0] }
  }
  $script:canonical = ConvertFrom-PilotOrder $rawOrder $cfg $references
  $script:session = New-PilotSession -BaseUrl https://pilot.example -TokenUrl https://login.example -Scope s -CarrierId 123 `
    -Credential ([pscredential]::new('id', (ConvertTo-SecureString 'synthetic' -AsPlainText -Force)))
}

Describe 'Pilot order translation' {
  It 'preserves Pilot order, source, item, terminal, location, contract, and product keys' {
    $canonical.pilotOrderId | Should -Be '10877997'
    $canonical.pilotSourceOrderId | Should -Be 'pilot-source-10877997'
    $canonical.stops[0].freight[0].pilotOrderItemId | Should -Be '11888001'
    $canonical.stops[0].locationCode | Should -Be '14673'
    $canonical.stops[1].locationCode | Should -Be '55979'
    $canonical.stops[0].freight[0].supplierContractId | Should -Be '10180'
    $canonical.stops[0].freight[0].supplierName | Should -Be 'CARGILL'
    $canonical.stops[0].freight[0].productCode | Should -Be 'B99-UL'
  }
  It 'describes the commodity with the product code and WRA description, nothing else' {
    $canonical.stops[0].freight[0].commodityName | Should -Be 'B99-UL / B99'
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.dispatchOrderItems[0].productCode = ''
    { ConvertFrom-PilotOrder $raw $cfg $references } | Should -Throw '*no productCode*'
    $raw.dispatchOrderItems[0].productCode = 'B99-UL'
    $raw.dispatchOrderItems[0].wraProductDescription = ''
    { ConvertFrom-PilotOrder $raw $cfg $references } | Should -Throw '*no wraProductDescription*'
  }
  It 'keeps one product code apart by the WRA product that says which tank' {
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second = $raw.dispatchOrderItems[0] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second.dispatchOrderItemId = 11888002
    $raw.dispatchOrderItems[0].productCode = 'NO2ULS'; $raw.dispatchOrderItems[0].wraProductLongName = 'Diesel'; $raw.dispatchOrderItems[0].wraProductDescription = 'DSL'
    $second.productCode = 'NO2ULS'; $second.wraProductLongName = 'Diesel'; $second.wraProductDescription = 'DSL-AS'
    $raw.dispatchOrderItems = @($raw.dispatchOrderItems[0], $second)
    @((ConvertFrom-PilotOrder $raw $cfg $references).stops[0].freight.commodityName) | Should -Be @('NO2ULS / DSL', 'NO2ULS / DSL-AS')
  }
  It 'builds a pickup and delivery with freight on both stops' {
    @($canonical.stops).Count | Should -Be 2
    @($canonical.stops.type) | Should -Be @('PU', 'DR')
    $canonical.stops[0].freight[0].quantity | Should -Be 4700
    $canonical.stops[1].freight[0].quantity | Should -Be 4700
  }
  It 'hydrates complete addresses while leaving company IDs unresolved for TMW mapping' {
    $canonical.stops[0].name | Should -Be 'EXAMPLE TERMINAL'
    $canonical.stops[0].address1 | Should -Be '100 TERMINAL WAY'
    $canonical.stops[0].address2 | Should -Be 'GATE 2'
    $canonical.stops[1].name | Should -Be 'EXAMPLE STORE 100'
    $canonical.stops[1].address1 | Should -Be '200 STORE ROAD'
    $canonical.stops[1].city | Should -Be 'KNOXVILLE'
  }
  It 'uses the Pilot wholesale bill-to' {
    $canonical.billto | Should -Be 'ACMEWHL'
    $cfg.create.division | Should -Be 'DIV'
    $cfg.create.scac | Should -Be 'SCAC'
  }
  It 'groups two products on the same route into two multi-freight stops' {
    $multi = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second = $multi.dispatchOrderItems[0] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second.dispatchOrderItemId = 11888002
    $second.gallons = 3000
    $second.productName = 'REGULAR UNLEADED'
    $multi.dispatchOrderItems = @($multi.dispatchOrderItems[0], $second)
    $converted = ConvertFrom-PilotOrder $multi $cfg $references
    @($converted.stops).Count | Should -Be 2
    @($converted.stops[0].freight).Count | Should -Be 2
  }
  It 'keeps suppliers on their items across multiple pickup and delivery stops' {
    $multi = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second = $multi.dispatchOrderItems[0] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second.dispatchOrderItemId = 11888002
    $second.lineOfOperationsSystemId = 14674
    $second.locationSystemId = 55980
    $second.looSystemId = 10181
    $multi.dispatchOrderItems = @($multi.dispatchOrderItems[0], $second)

    $terminal = $references.terminals['14673'] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $terminal.terminalId = 14674
    $terminal.name = 'SECOND TERMINAL'
    $location = $references.locations['55979'] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $location.locationSystemId = 55980
    $location.description = 'SECOND LOCATION'
    $contract = $references.contracts['10180'] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $contract.contractSystemId = 10181
    $contract.contractName = 'SECOND SUPPLIER'
    $multiReferences = [pscustomobject]@{
      locations = @{ '55979' = $references.locations['55979']; '55980' = $location }
      terminals = @{ '14673' = $references.terminals['14673']; '14674' = $terminal }
      contracts = @{ '10180' = $references.contracts['10180']; '10181' = $contract }
    }

    $converted = ConvertFrom-PilotOrder $multi $cfg $multiReferences
    @($converted.stops.type) | Should -Be @('PU', 'PU', 'DR', 'DR')
    $converted.stops[1].freight[0].supplierContractId | Should -Be '10181'
    $converted.stops[1].freight[0].supplierName | Should -Be 'SECOND SUPPLIER'
  }
  It 'stages an item with no pickup terminal as an UNKNOWN pickup with no address' {
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.dispatchOrderItems[0].lineOfOperationsSystemId = $null
    $converted = ConvertFrom-PilotOrder $raw $cfg $references
    $pickup = @($converted.stops | Where-Object type -eq 'PU')[0]
    $pickup.locationCode | Should -Be 'UNKNOWN'
    $pickup.name | Should -Be 'NO TERMINAL'
    $pickup.address1 | Should -BeNullOrEmpty
    $pickup.city | Should -BeNullOrEmpty
    @($converted.stops | Where-Object type -eq 'DR')[0].city | Should -Not -BeNullOrEmpty
    $pickupIndex = [array]::IndexOf(@($converted.stops), $pickup) + 1
    $command = New-TmwOrderCommand $converted $cfg
    $command.sql | Should -Not -Match "declare @city_code$pickupIndex int"
    $command.sql | Should -Match "rtrim\(s\.cmp_name\) in \('NO TERMINAL', 'NO LOCATION'\)"
    { New-DxArchivePlan $converted $cfg (Get-Date) } | Should -Not -Throw
  }
  It 'stages an item with no contract as an UNKNOWN supplier' {
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.dispatchOrderItems[0].looSystemId = $null
    $converted = ConvertFrom-PilotOrder $raw $cfg $references
    $freight = @($converted.stops)[0].freight[0]
    $freight.supplierContractId | Should -Be 'UNKNOWN'
    $freight.supplierName | Should -Be 'NO SUPPLIER'
    { New-TmwOrderCommand $converted $cfg } | Should -Not -Throw
  }
  It 'fails closed on data required to stage an order' {
    $bad = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $bad.dispatchOrderItems[0].gallons = 0
    { ConvertFrom-PilotOrder $bad $cfg $references } | Should -Throw '*no gallons*'
  }
  It 'stages ids missing from Pilot reference data with the id and no address' {
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.dispatchOrderItems[0].lineOfOperationsSystemId = 99999999
    $empty = [pscustomobject]@{ locations = @{}; terminals = @{}; contracts = @{} }
    $converted = ConvertFrom-PilotOrder $raw $cfg $empty
    $pickup = @($converted.stops | Where-Object type -eq 'PU')[0]
    $pickup.locationCode | Should -Be '99999999'
    $pickup.name | Should -Be 'NO TERMINAL'
    $pickup.address1 | Should -BeNullOrEmpty
    $drop = @($converted.stops | Where-Object type -eq 'DR')[0]
    $drop.locationCode | Should -Be '55979'
    $drop.name | Should -Be 'NO LOCATION'
    $drop.city | Should -BeNullOrEmpty
    $pickup.freight[0].supplierContractId | Should -Be '10180'
    $pickup.freight[0].supplierName | Should -Be 'NO SUPPLIER'
    $command = New-TmwOrderCommand $converted $cfg
    $command.sql | Should -Not -Match 'declare @city_code\d int'
    $command.sql | Should -Match "rtrim\(s\.cmp_name\) in \('NO TERMINAL', 'NO LOCATION'\)"
  }
  It 'stages a partial Pilot address with each missing part marked for dispatch' {
    $incomplete = $references | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable
    $incomplete.locations['55979'].address1 = ''
    $incomplete.locations['55979'].stateCode = ''
    $drop = @(@(ConvertFrom-PilotOrder $rawOrder $cfg $incomplete).stops | Where-Object type -eq 'DR')[0]
    $drop.address1 | Should -Be 'MISSING'
    $drop.state | Should -Be '??'
    $drop.city | Should -Not -Be 'MISSING'
  }
  It 'does not second-guess Pilot on an inactive contract' {
    $inactiveContract = $references.contracts['10180'] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $inactiveContract.isActive = $false
    $inactive = [pscustomobject]@{ locations = $references.locations; terminals = $references.terminals; contracts = @{ '10180' = $inactiveContract } }
    @(ConvertFrom-PilotOrder $rawOrder $cfg $inactive).Count | Should -Be 1
  }
  It 'uses explicit placeholders when Pilot omits display names' {
    $blankContract = $references.contracts['10180'] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $blankContract.contractName = ''
    $blankContract.contractDescription = ''
    $blankTerminal = $references.terminals['14673'] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $blankTerminal.name = ''
    $blankLocation = $references.locations['55979'] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $blankLocation.description = ''
    $blankOrder = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $blank = [pscustomobject]@{
      locations = @{ '55979' = $blankLocation }
      terminals = @{ '14673' = $blankTerminal }
      contracts = @{ '10180' = $blankContract }
    }
    $converted = ConvertFrom-PilotOrder $blankOrder $cfg $blank
    $converted.stops[0].freight[0].supplierName | Should -Be 'NO SUPPLIER'
    @($converted.stops | Where-Object type -eq 'PU')[0].name | Should -Be 'NO TERMINAL'
    @($converted.stops | Where-Object type -eq 'DR')[0].name | Should -Be 'NO LOCATION'
    $converted.stops[0].freight[0].commodityName | Should -Be 'B99-UL / B99'
  }
  It 'uses scheduled timestamps even when deliveryWindow fields disagree' {
    $canonical.deliveryWindowStart | Should -Be ([datetime]'2026-07-27T23:12:00')
    $canonical.deliveryWindowEnd | Should -Be ([datetime]'2026-07-28T05:48:00')
    foreach ($stop in $canonical.stops) {
      $stop.earliest | Should -Be ([datetime]'2026-07-27T23:12:00')
      $stop.latest | Should -Be ([datetime]'2026-07-28T05:48:00')
    }
  }
  It 'ignores absent or invalid deliveryWindow fields for translation and eligibility' {
    foreach ($value in @($null, 'not a date')) {
      $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $raw.deliveryWindowStartDateTime = $value
      $raw.deliveryWindowEndDateTime = $value
      Get-PilotOrderSkipReason $raw @(2) | Should -BeNullOrEmpty
      $converted = ConvertFrom-PilotOrder $raw $cfg $references
      $converted.deliveryWindowStart | Should -Be ([datetime]$raw.scheduledStartDateTime)
      $converted.deliveryWindowEnd | Should -Be ([datetime]$raw.scheduledEndDateTime)
    }
  }
  It 'does not fall back to deliveryWindow when either scheduled timestamp is missing' {
    foreach ($field in 'scheduledStartDateTime', 'scheduledEndDateTime') {
      $bad = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $bad.$field = $null
      Get-PilotOrderSkipReason $bad @(2) | Should -Be 'no scheduled window'
      { ConvertFrom-PilotOrder $bad $cfg $references } | Should -Throw '*no scheduled window*'
    }
  }
  It 'refuses equal or reversed scheduled timestamps even with valid deliveryWindow fields' {
    foreach ($minutes in 0, -1) {
      $bad = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $bad.scheduledEndDateTime = ([datetime]$bad.scheduledStartDateTime).AddMinutes($minutes).ToString('s')
      Get-PilotOrderSkipReason $bad @(2) | Should -Be 'scheduled window ends before it starts'
      { ConvertFrom-PilotOrder $bad $cfg $references } | Should -Throw '*scheduled window ends before it starts*'
    }
  }
  It 'fails closed when a stop does not fit the TMW display fields' {
    $tooLong = $canonical | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $tooLong.stops[0].address1 = '12345678901234567890123456789012345678901'
    { New-TmwOrderCommand $tooLong $cfg } | Should -Throw '*address1 must fit TMW varchar(40)*'
  }
}

Describe 'required order fields' {
  It 'preserves native timestamps and invariant strings under <culture>' -ForEach @(
    @{ culture = 'en-US' }, @{ culture = 'en-GB' }, @{ culture = 'de-DE' }
  ) {
    $prior = [Globalization.CultureInfo]::CurrentCulture
    try {
      [Globalization.CultureInfo]::CurrentCulture = [Globalization.CultureInfo]$culture
      $native = Get-Content (Join-Path $fixtures 'pilot-order.json') -Raw | ConvertFrom-Json
      $raw = $native[0]
      $raw.scheduledStartDateTime | Should -BeOfType ([datetime])
      $raw.scheduledEndDateTime = $raw.scheduledStartDateTime.AddMilliseconds(250)
      Get-PilotOrderSkipReason $raw | Should -BeNullOrEmpty
      (ConvertFrom-PilotOrder $raw $cfg $references).stops[0].latest.Ticks | Should -Be $raw.scheduledEndDateTime.Ticks
      $raw.scheduledStartDateTime = '2026-07-27T23:12:00'
      $raw.scheduledEndDateTime = '2026-07-28T05:48:00'
      $raw.dispatchOrderItems[0].gallons = '0.5'
      Get-PilotOrderSkipReason $raw | Should -BeNullOrEmpty
      (ConvertFrom-PilotOrder $raw $cfg $references).stops[0].earliest | Should -Be ([datetime]'2026-07-27T23:12:00')
      $raw.dispatchOrderItems[0].gallons = '1.2.3'
      Get-PilotOrderSkipReason $raw | Should -Be 'no gallons on item 11888001'
    } finally { [Globalization.CultureInfo]::CurrentCulture = $prior }
  }

  It 'holds blank <field> (<kind>) before lookups and conversion' -ForEach @(
    foreach ($field in 'dispatchOrderId', 'scheduledStartDateTime', 'scheduledEndDateTime', 'dispatchOrderStatusTypeId', 'gallons', 'dispatchOrderItemId', 'locationSystemId', 'productCode', 'wraProductDescription') {
      foreach ($blank in @(@{ kind = 'null'; value = $null }, @{ kind = 'empty'; value = '' }, @{ kind = 'whitespace'; value = '  ' })) {
        @{ field = $field; kind = $blank.kind; value = $blank.value; itemField = $field -in @('gallons', 'dispatchOrderItemId', 'locationSystemId', 'productCode', 'wraProductDescription') }
      }
    }
  ) {
    $bad = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    if ($itemField) { $bad.dispatchOrderItems[0].$field = $value } else { $bad.$field = $value }
    Mock Get-PilotOrder { @($bad) }
    Mock Get-PilotReferenceData { throw 'invalid data reached lookups' }
    Mock Write-Log
    Get-PilotOrderSkipReason $bad | Should -Not -BeNullOrEmpty
    @(Receive-PilotOrders $cfg $session 30).Count | Should -Be 0
    Should -Invoke Get-PilotReferenceData -Times 0 -Exactly
    { ConvertFrom-PilotOrder $bad $cfg $references } | Should -Throw
  }

  It 'normalizes blank optional <field> (<kind>) to UNKNOWN' -ForEach @(
    foreach ($field in 'lineOfOperationsSystemId', 'looSystemId') {
      foreach ($blank in @(@{ kind = 'null'; value = $null }, @{ kind = 'empty'; value = '' }, @{ kind = 'whitespace'; value = '  ' })) {
        @{ field = $field; kind = $blank.kind; value = $blank.value }
      }
    }
  ) {
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.dispatchOrderItems[0].$field = $value
    Get-PilotOrderSkipReason $raw | Should -BeNullOrEmpty
    $converted = ConvertFrom-PilotOrder $raw $cfg $references
    if ($field -eq 'looSystemId') {
      $converted.stops[0].freight[0].supplierContractId | Should -Be 'UNKNOWN'
    } else { $converted.stops[0].locationCode | Should -Be 'UNKNOWN' }
    { New-TmwOrderCommand $converted $cfg } | Should -Not -Throw
  }

  It 'holds the whole order for an incomplete second active item and permits a corrected retry' {
    $bad = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second = $bad.dispatchOrderItems[0] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second.dispatchOrderItemId = 11888002
    $second.productCode = ' '
    $bad.dispatchOrderItems = @($bad.dispatchOrderItems[0], $second)
    $cached = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $cached | Add-Member -NotePropertyName directory -NotePropertyValue (Join-Path $TestDrive 'required-fields')
    Mock Get-PilotOrder { @($bad) }
    Mock Get-PilotReferenceData { $references }
    Mock Write-Log
    @(Receive-PilotOrders $cached $session 30).Count | Should -Be 0
    @(Receive-PilotOrders $cached $session 30).Count | Should -Be 0
    Should -Invoke Get-PilotReferenceData -Times 0 -Exactly
    Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -eq 'Skipped: 10877997, no productCode on item 11888002' }
    $bad.dispatchOrderItems[1].productCode = '87'
    @(Receive-PilotOrders $cached $session 30).Count | Should -Be 1
    Should -Invoke Get-PilotReferenceData -Times 1 -Exactly
  }

  It 'does not require unused product identifiers when the required product fields exist' {
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.dispatchOrderItems[0].productSystemId = $null
    $raw.dispatchOrderItems[0].wraProductSystemId = $null
    Get-PilotOrderSkipReason $raw | Should -BeNullOrEmpty
    (ConvertFrom-PilotOrder $raw $cfg $references).stops[0].freight[0].productCode | Should -Be 'B99-UL'
  }

  It 'never uses the old delivery-location fallback' {
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.dispatchOrderItems[0].locationSystemId = $null
    $raw.dispatchOrderItems[0] | Add-Member -NotePropertyName customerLocationSystemId -NotePropertyValue 55979 -Force
    Get-PilotOrderSkipReason $raw | Should -Be 'no locationSystemId on item 11888001'
    { ConvertFrom-PilotOrder $raw $cfg $references } | Should -Throw '*no locationSystemId*'
  }

  It 'holds malformed dates and gallons rather than aborting the poll' {
    foreach ($field in 'scheduledStartDateTime', 'scheduledEndDateTime', 'gallons') {
      $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      if ($field -eq 'gallons') { $raw.dispatchOrderItems[0].$field = 'not a number' } else { $raw.$field = 'not a date' }
      Get-PilotOrderSkipReason $raw | Should -Not -BeNullOrEmpty
    }
  }
}

Describe 'exact configured polling window' {
  BeforeAll {
    $script:fixedNow = [datetime]::SpecifyKind([datetime]'2026-10-29T12:00:00', [DateTimeKind]::Local)
    $script:futureCfg = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $futureCfg.poll | Add-Member -NotePropertyName start_from -NotePropertyValue 'now' -Force
    $futureCfg.poll | Add-Member -NotePropertyName lookback_days -NotePropertyValue 0 -Force
    $futureCfg.poll.window_days = 14
  }
  It 'keeps the default midnight and lookback behavior' {
    $legacy = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $legacy.poll | Add-Member -NotePropertyName lookback_days -NotePropertyValue 7 -Force
    $legacy.poll.window_days = 30
    $w = Get-PilotOrderWindow $legacy -Now $fixedNow
    $w.exact | Should -BeFalse
    $w.start | Should -Be $fixedNow.Date.AddDays(-7)
    $w.queryEnd | Should -Be $fixedNow.Date.AddDays(23)
  }
  It 'reads covering dates but admits the configured exact 14-day interval' {
    $w = Get-PilotOrderWindow $futureCfg -Now $fixedNow
    $w.start | Should -Be $fixedNow
    $w.end | Should -Be $fixedNow.AddDays(14)
    $w.queryStart | Should -Be $fixedNow.Date
    $w.queryEnd | Should -Be $fixedNow.Date.AddDays(15)
  }
  It 'accepts <name> at the exact scheduled-start boundary' -ForEach @(
    @{ name = 'one tick before now'; ticks = -1L; accepted = $false },
    @{ name = 'now'; ticks = 0L; accepted = $true },
    @{ name = 'inside'; ticks = [TimeSpan]::FromDays(1).Ticks; accepted = $true },
    @{ name = 'last tick'; ticks = [TimeSpan]::FromDays(14).Ticks - 1; accepted = $true },
    @{ name = 'end'; ticks = [TimeSpan]::FromDays(14).Ticks; accepted = $false },
    @{ name = 'after end'; ticks = [TimeSpan]::FromDays(15).Ticks; accepted = $false }
  ) {
    $w = Get-PilotOrderWindow $futureCfg -Now $fixedNow
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.scheduledStartDateTime = $fixedNow.AddTicks($ticks)
    $raw.scheduledEndDateTime = $raw.scheduledStartDateTime.AddHours(1)
    [string]::IsNullOrEmpty((Get-PilotOrderSkipReason $raw @(2) $w)) | Should -Be $accepted
  }
  It 'compares instants across native UTC and explicit-offset representations under <culture>' -ForEach @(
    @{ culture = 'en-US' }, @{ culture = 'en-GB' }, @{ culture = 'de-DE' }
  ) {
    $old = [cultureinfo]::CurrentCulture
    try {
      [cultureinfo]::CurrentCulture = [cultureinfo]$culture
      $w = Get-PilotOrderWindow $futureCfg -Now $fixedNow
      foreach ($ticks in -1L, 0L) {
        $instant = [DateTimeOffset]$fixedNow.AddTicks($ticks)
        foreach ($start in @($instant.UtcDateTime, $instant.ToOffset([TimeSpan]::FromHours(5)).ToString('o'))) {
          $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
          $raw.scheduledStartDateTime = $start
          $raw.scheduledEndDateTime = $instant.AddHours(1).ToString('o')
          [string]::IsNullOrEmpty((Get-PilotOrderSkipReason $raw @(2) $w)) | Should -Be ($ticks -eq 0)
        }
      }
    } finally { [cultureinfo]::CurrentCulture = $old }
  }
  It 'captures the clock once and filters before lookups, including the partial last day' {
    $records = foreach ($days in -1, 0, 13, 14) {
      $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $raw.dispatchOrderId = 100 + $days
      $raw.scheduledStartDateTime = $fixedNow.AddDays($days).AddMinutes(1)
      $raw.scheduledEndDateTime = $raw.scheduledStartDateTime.AddHours(1)
      $raw
    }
    Mock Get-Date { $fixedNow }
    Mock Get-PilotOrder { $records }
    Mock Get-PilotReferenceData { $references }
    Mock Write-Log
    @(Receive-PilotOrders $futureCfg $session).pilotOrderId | Should -Be @('100', '113')
    Should -Invoke Get-Date -Times 1 -Exactly
    Should -Invoke Get-PilotOrder -Times 2 -Exactly
    Should -Invoke Get-PilotOrder -Times 1 -Exactly -ParameterFilter { $StartDate -eq $fixedNow.Date -and $EndDate -eq $fixedNow.Date.AddDays(7) }
    Should -Invoke Get-PilotOrder -Times 1 -Exactly -ParameterFilter { $StartDate -eq $fixedNow.Date.AddDays(7) -and $EndDate -eq $fixedNow.Date.AddDays(15) }
    Should -Invoke Get-PilotReferenceData -Times 1 -Exactly -ParameterFilter { @($Records).dispatchOrderId -join ',' -eq '100,113' }
  }
  It 'uses the same bounds in the standalone selector' {
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.scheduledStartDateTime = $fixedNow.AddMinutes(-1)
    $raw.scheduledEndDateTime = $fixedNow.AddHours(1)
    Mock Get-Date { $fixedNow }
    @(Select-PilotOrdersToProcess @($raw) $futureCfg).Count | Should -Be 0
  }
  It 'leaves a retained staged entry unchanged even when its start is now past' {
    $cachedCfg = $futureCfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $cachedCfg | Add-Member -NotePropertyName directory -NotePropertyValue (Join-Path $TestDrive 'future-staged') -Force
    $dir = Get-PilotOrderCacheDir $cachedCfg
    Set-PilotOrderCache $dir $rawOrder.dispatchOrderId 'staged' 'synthetic-tmw-id' $rawOrder
    $path = Join-Path $dir "$($rawOrder.dispatchOrderId).json"
    $before = (Get-FileHash $path).Hash
    Mock Get-Date { $fixedNow }
    Mock Get-PilotOrder { @($rawOrder) }
    Mock Get-PilotReferenceData { throw 'staged must not read references' }
    Mock Write-Log
    @(Receive-PilotOrders $cachedCfg $session).Count | Should -Be 0
    (Get-FileHash $path).Hash | Should -Be $before
    Should -Invoke Get-PilotReferenceData -Times 0 -Exactly
  }
  It 'keeps both horizon and lookback configurable' {
    $branch = $futureCfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $branch.poll.window_days = 7
    $branch.poll.lookback_days = 2
    $w = Get-PilotOrderWindow $branch -Now $fixedNow
    $w.start | Should -Be $fixedNow.AddDays(-2)
    $w.end | Should -Be $fixedNow.AddDays(5)
  }
  It 'refuses invalid anchors and overlong date-only requests before reading Pilot' {
    $bad = $futureCfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $bad.poll.start_from = 'invalid'
    Mock Get-PilotOrder { throw 'must not read' }
    { Receive-PilotOrders $bad $session } | Should -Throw '*poll.start_from*'
    $bad.poll.start_from = 'now'
    $bad.poll.window_days = 30
    Mock Get-Date { $fixedNow }
    { Receive-PilotOrders $bad $session } | Should -Throw '*30-day Pilot date query*'
    Should -Invoke Get-PilotOrder -Times 0 -Exactly
  }
}

Describe 'poll window and filtering' {
  It 'confirms the cached order in a fresh process on the next poll' {
    $poll = {
      param($root,$cache,$id)
      $ErrorActionPreference = 'Stop'
      $module = Import-Module "$root/PilotCarrierIntegration/PilotCarrierIntegration.psd1" -PassThru
      & $module {
        param($root,$cache,$id)
        $cfg = Get-Content "$root/tests/fixtures/order-settings.json" -Raw | ConvertFrom-Json
        $cfg | Add-Member directory $cache -Force
        $cfg.poll | Add-Member confirm_first_intake $true
        function Get-PilotOrder { (Get-Content "$root/tests/fixtures/pilot-order.json" -Raw | ConvertFrom-Json)[0] }
        function Get-PilotReferenceData { @{terminals=@{};locations=@{};contracts=@{}} }
        function Write-Log { }
        @(Receive-PilotOrders $cfg ([pscustomobject]@{}) 30 $id 1).Count
      } $root $cache $id
    }
    $root = Split-Path $PSScriptRoot
    $cache = Join-Path $TestDrive 'fresh-process'
    foreach ($id in 1..3) {
      $result = & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -Command $poll -Args $root,$cache,$id
      $LASTEXITCODE | Should -Be 0
      [int]$result | Should -Be ([int]($id -gt 1))
    }
    foreach ($stop in $canonical.stops) {
      @($stop.psobject.Properties.Name)[-3..-1] | Should -Be @('earliest','latest','freight')
    }
  }
  It 'requires consecutive matching eligible polls only for first intake' {
    $candidate = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $settings = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $settings | Add-Member directory (Join-Path $TestDrive 'confirm') -Force
    $settings.poll | Add-Member confirm_first_intake $true
    Mock Get-PilotOrder -ModuleName PilotCarrierIntegration { if ($candidate) { $candidate } }
    Mock Get-PilotReferenceData -ModuleName PilotCarrierIntegration { $references }
    Mock Write-Log -ModuleName PilotCarrierIntegration
    @(Receive-PilotOrders $settings $session 30 '1' 1).Count | Should -Be 0
    @(Receive-PilotOrders $settings $session 30 '1' 1).Count | Should -Be 0
    $candidate.dispatchOrderItems[0].gallons = 6900
    @(Receive-PilotOrders $settings $session 30 '2' 1).Count | Should -Be 0
    $snapshot = Join-Path (Get-PilotOrderCacheDir $settings) 'first-intake/last-poll.json'
    $beforeRetry = (Get-FileHash $snapshot).Hash
    @(Receive-PilotOrders $settings $session 30 '1' 2).Count | Should -Be 0
    (Get-FileHash $snapshot).Hash | Should -Be $beforeRetry
    $candidate | Add-Member lastUpdatedDateTime '2026-12-07T12:00:01' -Force
    @(Receive-PilotOrders $settings $session 30 '3' 1).Count | Should -Be 1
    $saved = $candidate; $candidate = $null
    @(Receive-PilotOrders $settings $session 30 '4' 1).Count | Should -Be 0
    $candidate = $saved
    @(Receive-PilotOrders $settings $session 30 '5' 1).Count | Should -Be 0
    $candidate.dispatchOrderStatusTypeId = 4
    @(Receive-PilotOrders $settings $session 30 '6' 1).Count | Should -Be 0
    $candidate.dispatchOrderStatusTypeId = 2
    @(Receive-PilotOrders $settings $session 30 '7' 1).Count | Should -Be 0
    @(Receive-PilotOrders $settings $session 30 '8' 1).Count | Should -Be 1
    Set-PilotOrderCache (Get-PilotOrderCacheDir $settings) $candidate.dispatchOrderId 'staged' '123' $candidate $references
    $candidate.dispatchOrderItems[0].gallons = 7000
    @(Receive-PilotOrders $settings $session 30 '9' 2).Count | Should -Be 1
  }
  It 'refuses a one-day window that can drop straddling loads' {
    { Receive-PilotOrders ([pscustomobject]@{}) $session 1 } | Should -Throw
  }
  It 'stages only good loads: Scheduled, a scheduled window, active items all with gallons' {
    $item = [pscustomobject]@{ dispatchOrderItemId = 7; gallons = 7500; isDeleted = $false; locationSystemId = 55979; productCode = '87'; wraProductDescription = 'UNL' }
    $win = @{ scheduledStartDateTime = '2026-09-28T12:00:00'; scheduledEndDateTime = '2026-09-28T16:00:00' }
    $w = $win + @{ dispatchOrderItems = @($item) }
    $records = @(
      [pscustomobject](@{ dispatchOrderId = 1; dispatchOrderStatusTypeId = 2 } + $w)
      [pscustomobject](@{ dispatchOrderId = 2; dispatchOrderStatusTypeId = 4; dispatchOrderStatusTypeName = 'Kiosked' } + $w)
      [pscustomobject](@{ dispatchOrderId = 3; dispatchOrderStatusTypeId = 1 } + $w)
      [pscustomobject]@{ dispatchOrderId = 4; dispatchOrderStatusTypeId = 2; dispatchOrderItems = @($item) }
      [pscustomobject]@{ dispatchOrderId = 5; dispatchOrderStatusTypeId = 2; scheduledStartDateTime = '2026-09-28T16:00:00'; scheduledEndDateTime = '2026-09-28T12:00:00'; dispatchOrderItems = @($item) }
      [pscustomobject](@{ dispatchOrderId = 6; dispatchOrderStatusTypeId = 2 } + $win + @{ dispatchOrderItems = @() })
      [pscustomobject](@{ dispatchOrderId = 7; dispatchOrderStatusTypeId = 2 } + $win + @{ dispatchOrderItems = @([pscustomobject]@{ dispatchOrderItemId = 8; gallons = 0; isDeleted = $false }) })
    )
    @(Select-PilotOrdersToProcess $records $cfg).dispatchOrderId | Should -Be @(1)
    @($records | ForEach-Object { Get-PilotOrderSkipReason $_ @(2) }) | Should -Be @(
      'status 4 Kiosked', 'status 1', 'no scheduled window', 'scheduled window ends before it starts', 'no active items',
      'no gallons on item 8; no locationSystemId on item 8; no productCode on item 8; no wraProductDescription on item 8')
    $cfg2 = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $cfg2.poll.include_statuses = @(1, 2)
    @(Select-PilotOrdersToProcess $records $cfg2).dispatchOrderId | Should -Be @(1)
  }
  It 'reads no reference data when every order is Kiosked' {
      $kiosked = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $kiosked.dispatchOrderStatusTypeId = 4
      Mock Get-PilotOrder -ModuleName PilotCarrierIntegration { @($kiosked) }
      Mock Get-PilotReferenceData -ModuleName PilotCarrierIntegration { $references }
      @(Receive-PilotOrders $cfg $session 30).Count | Should -Be 0
      Should -Invoke Get-PilotReferenceData -ModuleName PilotCarrierIntegration -Times 0
  }
  It 'skips a bad order without blocking a good one, and logs its reason once' {
      $bad = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $bad.dispatchOrderId = 999
      $bad.dispatchOrderItems[0].gallons = 0
      $cached = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $cached | Add-Member -NotePropertyName directory -NotePropertyValue (Join-Path $TestDrive 'skip-job') -Force
      Mock Get-PilotOrder -ModuleName PilotCarrierIntegration { @($bad, $rawOrder) }
      Mock Get-PilotReferenceData -ModuleName PilotCarrierIntegration { $references }
      Mock Write-Log -ModuleName PilotCarrierIntegration
      $received = @(Receive-PilotOrders $cached $session 30)
      $received.Count | Should -Be 1
      $received[0].pilotOrderId | Should -Be '10877997'
      @(Receive-PilotOrders $cached $session 30).Count | Should -Be 1
      Should -Invoke Write-Log -ModuleName PilotCarrierIntegration -Times 1 -Exactly -ParameterFilter { $Message -like 'Skipped: 999, no gallons on item *' }
      (Get-Content (Join-Path $TestDrive 'skip-job/cache/999.json') -Raw | ConvertFrom-Json).state | Should -Be 'skipped'
  }
  It 'passes over an order already staged before reading anything else' {
      $cached = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $cached | Add-Member -NotePropertyName directory -NotePropertyValue (Join-Path $TestDrive 'staged-job') -Force
      New-Item -ItemType Directory (Join-Path $TestDrive 'staged-job/cache') -Force | Out-Null
      Set-PilotOrderCache (Join-Path $TestDrive 'staged-job/cache') 10877997 'staged' '10686484' $rawOrder
      Mock Get-PilotOrder -ModuleName PilotCarrierIntegration { @($rawOrder) }
      Mock Get-PilotReferenceData -ModuleName PilotCarrierIntegration { $references }
      Mock Write-Log -ModuleName PilotCarrierIntegration
      @(Receive-PilotOrders $cached $session 30).Count | Should -Be 0
      Should -Invoke Get-PilotReferenceData -ModuleName PilotCarrierIntegration -Times 0
      Should -Invoke Write-Log -ModuleName PilotCarrierIntegration -ParameterFilter { $Message -eq 'Pilot  : 1 orders read, 1 already staged, 0 of them changed, 0 skipped, 0 to stage' }
  }
  It 'sends a staged order whose record changed back to TMW, and keeps the entry until TMW takes it' {
      $cached = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $cached | Add-Member -NotePropertyName directory -NotePropertyValue (Join-Path $TestDrive 'staged-refresh') -Force
      $dir = Join-Path $TestDrive 'staged-refresh/cache'
      Set-PilotOrderCache $dir 10877997 'staged' '10686484' $rawOrder $canonical.references
      $first = Get-Content (Join-Path $dir '10877997.json') -Raw | ConvertFrom-Json
      Mock Get-PilotOrder -ModuleName PilotCarrierIntegration { @($rawOrder) }
      Mock Get-PilotReferenceData -ModuleName PilotCarrierIntegration { $references }
      Mock Write-Log -ModuleName PilotCarrierIntegration
      @(Receive-PilotOrders $cached $session 30).Count | Should -Be 0
      Should -Invoke Get-PilotReferenceData -ModuleName PilotCarrierIntegration -Times 0
      $changed = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $changed.dispatchOrderItems[0].gallons = 9999
      Mock Get-PilotOrder -ModuleName PilotCarrierIntegration { @($changed) }
      $again = @(Receive-PilotOrders $cached $session 30)
      $again.Count | Should -Be 1
      $again[0].pilotOrderId | Should -Be '10877997'
      @($again[0].stops)[0].freight[0].quantity | Should -Be 9999
      Should -Invoke Write-Log -ModuleName PilotCarrierIntegration -ParameterFilter { $Message -eq 'Pilot  : 1 orders read, 1 already staged, 1 of them changed, 0 skipped, 0 to stage' }
      $kept = Get-Content (Join-Path $dir '10877997.json') -Raw | ConvertFrom-Json
      $kept.updated_at | Should -Be $first.updated_at
      $kept.pilot_hash | Should -Be $first.pilot_hash
      $kept.state | Should -Be 'staged'
  }
  It 'notes a changed staged order once when its new record cannot be translated' {
      $cached = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $cached | Add-Member -NotePropertyName directory -NotePropertyValue (Join-Path $TestDrive 'staged-untranslatable') -Force
      $dir = Join-Path $TestDrive 'staged-untranslatable/cache'
      Set-PilotOrderCache $dir 10877997 'staged' '10686484' $rawOrder $canonical.references
      $changed = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $changed.dispatchOrderItems[0].gallons = 9999
      Mock Get-PilotOrder -ModuleName PilotCarrierIntegration { @($changed) }
      Mock Get-PilotReferenceData -ModuleName PilotCarrierIntegration { $references }
      Mock ConvertFrom-PilotOrder -ModuleName PilotCarrierIntegration { throw 'no route' }
      Mock Write-Log -ModuleName PilotCarrierIntegration
      @(Receive-PilotOrders $cached $session 30).Count | Should -Be 0
      @(Receive-PilotOrders $cached $session 30).Count | Should -Be 0
      Should -Invoke Write-Log -ModuleName PilotCarrierIntegration -Times 1 -Exactly -ParameterFilter { $Message -eq 'Staged : 10877997, TMW order 10686484, now no route' }
      $kept = Get-Content (Join-Path $dir '10877997.json') -Raw | ConvertFrom-Json
      $kept.state | Should -Be 'staged'
      $kept.note | Should -Be 'no route'
      $kept.pilot.dispatchOrderItems[0].gallons | Should -Be 9999
  }
  It 'keeps a staged order staged when its record would not stage today, and says why once' {
      $cached = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $cached | Add-Member -NotePropertyName directory -NotePropertyValue (Join-Path $TestDrive 'staged-note') -Force
      $dir = Join-Path $TestDrive 'staged-note/cache'
      Set-PilotOrderCache $dir 10877997 'staged' '10686484' $rawOrder $canonical.references
      $kiosked = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
      $kiosked.dispatchOrderStatusTypeId = 4
      $kiosked | Add-Member -NotePropertyName dispatchOrderStatusTypeName -NotePropertyValue 'Kiosked' -Force
      Mock Get-PilotOrder -ModuleName PilotCarrierIntegration { @($kiosked) }
      Mock Get-PilotReferenceData -ModuleName PilotCarrierIntegration { throw 'staged must not read references' }
      Mock Write-Log -ModuleName PilotCarrierIntegration
      @(Receive-PilotOrders $cached $session 30).Count | Should -Be 0
      $noted = Get-Content (Join-Path $dir '10877997.json') -Raw | ConvertFrom-Json
      @(Receive-PilotOrders $cached $session 30).Count | Should -Be 0
      Should -Invoke Write-Log -ModuleName PilotCarrierIntegration -Times 1 -Exactly -ParameterFilter { $Message -eq 'Staged : 10877997, TMW order 10686484, now status 4 Kiosked' }
      Should -Invoke Write-Log -ModuleName PilotCarrierIntegration -Times 2 -Exactly -ParameterFilter { $Message -eq 'Pilot  : 1 orders read, 1 already staged, 0 of them changed, 0 skipped, 0 to stage' }
      $kept = Get-Content (Join-Path $dir '10877997.json') -Raw | ConvertFrom-Json
      $kept.updated_at | Should -Be $noted.updated_at
      $kept.state | Should -Be 'staged'
      $kept.tmw_order | Should -Be '10686484'
      $kept.note | Should -Be 'status 4 Kiosked'
      $kept.pilot.dispatchOrderStatusTypeId | Should -Be 4
      $kept.references.terminals.'14673'.name | Should -Be 'EXAMPLE TERMINAL'
      Should -Invoke Get-PilotReferenceData -ModuleName PilotCarrierIntegration -Times 0
  }
  It 'never lets a skip replace a staged entry' {
      $dir = Join-Path $TestDrive 'staged-guard/cache'
      Set-PilotOrderCache $dir 10877997 'staged' '10686484' $rawOrder
      { Skip-PilotOrder $dir 10877997 'status 4 Kiosked' $rawOrder } | Should -Throw '*staged in TMW*'
      (Get-Content (Join-Path $dir '10877997.json') -Raw | ConvertFrom-Json).state | Should -Be 'staged'
  }
}

Describe 'direct TMW DataExchange staging' {
  BeforeAll {
    $script:writeCfg = $cfg | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $script:archive = New-DxArchivePlan $canonical $writeCfg ([datetime]'2026-08-01T12:00:00')
    $script:laterArchive = New-DxArchivePlan $canonical $writeCfg ([datetime]'2026-08-01T13:00:00')
    $changed = $canonical | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    foreach ($stop in @($changed.stops)) { $stop.freight[0].quantity = [decimal]$stop.freight[0].quantity + 1 }
    $script:changedArchive = New-DxArchivePlan $changed $writeCfg ([datetime]'2026-08-01T13:00:00')
    $script:command = New-TmwOrderCommand $canonical $writeCfg -Now ([datetime]'2026-08-01T12:00:00')
    $multiRaw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second = $multiRaw.dispatchOrderItems[0] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $second.dispatchOrderItemId = 11888002
    $second.productName = 'REGULAR UNLEADED'
    $multiRaw.dispatchOrderItems = @($multiRaw.dispatchOrderItems[0], $second)
    $script:multiCommand = New-TmwOrderCommand (ConvertFrom-PilotOrder $multiRaw $writeCfg $references) $writeCfg
  }
  It 'builds a complete version-39 archive with raw mapping values' {
    $archive.sourceName | Should -Match '^PILOTAPI\.10877997\.[0-9a-f]{64}$'
    @($archive.rows).Count | Should -Be 30
    @($archive.rows | Where-Object { $_.fields.dx_field001.Trim() -eq '03' }).Count | Should -Be 2
    @($archive.rows | Where-Object { $_.fields.dx_field001.Trim() -eq '04' }).Count | Should -Be 2
    $freight = @($archive.rows | Where-Object { $_.fields.dx_field001.Trim() -eq '04' })[0]
    $freight.fields.dx_field013.Trim() | Should -Be 'B99-UL / B99'
    $freight.fields.dx_field014 | Should -Be '        '
    $pickupAddress = @($archive.rows | Where-Object { $_.fields.dx_field001.Trim() -eq '06' -and $_.fields.dx_field003.Trim() -eq 'ST' })[0]
    $pickupAddress.fields.dx_field005.Trim() | Should -Be '100 TERMINAL WAY'
    $pickupAddress.fields.dx_field006.Trim() | Should -Be 'GATE 2'
    $supplierId = @($archive.rows | Where-Object {
      $_.stopIndex -eq 1 -and $_.freightIndex -eq 1 -and $_.fields.dx_field003.Trim() -eq 'SID'
    })[0]
    $supplierId.fields.dx_field004.Trim() | Should -Be '10180'
    $supplierName = @($archive.rows | Where-Object {
      $_.stopIndex -eq 1 -and $_.freightIndex -eq 1 -and $_.fields.dx_field003.Trim() -eq 'SUN'
    })[0]
    $supplierName.fields.dx_field004.Trim() | Should -Be 'CARGILL'
    @($archive.rows | Where-Object {
      $_.fields.dx_field001.Trim() -eq '06' -and $_.fields.dx_field003.Trim() -eq 'SU'
    }).fields.dx_field004.Trim() | Should -Be @('CARGILL')
    @($archive.rows | Where-Object {
      $_.stopIndex -eq 0 -and $_.fields.dx_field001.Trim() -eq '05' -and
      $_.fields.dx_field003.Trim() -eq 'SUP'
    }).fields.dx_field004.Trim() | Should -Be @('CARGILL')
    @($archive.rows | Where-Object {
      $_.stopIndex -gt 0 -and $_.freightIndex -gt 0 -and
      $_.fields.dx_field003.Trim() -eq 'PO'
    }).fields.dx_field004.Trim() | Should -Be @('11888001', '11888001')
    @($archive.rows | Where-Object { $_.fields.dx_field003.Trim() -eq 'SCA' }).fields.dx_field004.Trim() |
      Should -Contain 'SCAC'
    @($archive.rows | Where-Object { $_.fields.dx_field003.Trim() -eq '_R1' }).fields.dx_field004.Trim() |
      Should -Contain 'DIV'
  }
  It 'fingerprints business payloads independently of intake time' {
    $archive.fingerprint | Should -Match '^[0-9a-f]{64}$'
    $laterArchive.fingerprint | Should -Be $archive.fingerprint
    $laterArchive.sourceName | Should -Be $archive.sourceName
    $changedArchive.fingerprint | Should -Not -Be $archive.fingerprint
  }
  It 'uses one transaction, one order lock, and only vendor DX procedures' {
    $command.sql | Should -Match 'begin transaction'
    $command.sql | Should -Match 'sp_getapplock'
    $command.sql | Should -Match 'dx_add_neworder_stop'
    $multiCommand.sql | Should -Match 'dx_add_neworder_freight_to_stop'
    # the freight-to-stop proc copies the count unit into fgt_unit, so a PCS here arrived as PCS in TMW
    $multiCommand.sql | Should -Match "dx_add_neworder_freight_to_stop 'N', @stop_number, 'UNKNOWN', @cmd\d+_\d+, 0, 'LBS', 0, '', @qty\d+_\d+, 'GAL'"
    $command.sql | Should -Match 'dx_create_order_from_stops'
    $command.sql | Should -Match 'dx_add_refnumber_to_order'
    $command.sql | Should -Match 'dx_add_refnumber_to_freight'
    $command.sql | Should -Match "'SCA', @scac"
    $command.sql | Should -Match "'Y', @division"
    $command.sql | Should -Not -Match '(?im)^\s*(create|alter|drop)\s+(table|proc|view|function|trigger)'
  }
  It 'requires EDI/PILOT/state 10 before commit' {
    $command.sql | Should -Not -Match '\bedi_trading_partner\b'
    $command.sql | Should -Match 'from dbo.edi_tender_partner where etp_partnerId = @partner'
    $command.sql | Should -Match "dx_entitytype = 'TPSettings'\) <> 39"
    $command.sql | Should -Match "ord_order_source = 'EDI'"
    $command.sql | Should -Match 'ord_editradingpartner = @partner'
    $command.sql | Should -Match 'ord_edistate = 10'
    $command.sql | Should -Match 'ord_revtype1 = @division'
    $command.sql | Should -Match "ref_type = 'SCA' and ref_number = @scac"
    $command.sql | Should -Match "case when @commit = 1 then 'CREATED' else 'VALIDATED'"
  }
  It 'uses valid placeholders internally and keeps raw company values in the archive mapping rows' {
    $command.sql | Should -Match "dx_add_neworder_stop 'N', @mv, 1, 'LLD', 'UNKNOWN'"
    $command.sql | Should -Match "cmp_id = 'UNKNOWN'"
    $command.sql | Should -Match 'dx_movenumber'
    $command.sql | Should -Match '@partner, @supplier, @ordnum output'
    @($command.parameters | Where-Object name -eq '@supplier').value | Should -Be 'UNKNOWN'
    $command.sql | Should -Match 'supplier must remain UNKNOWN for DX mapping'
    $command.sql | Should -Not -Match '@tmwsup|set fgt_supplier'
    $command.sql | Should -Match "'SID', @supid1_1"
    $command.sql | Should -Match "'SUN', @supname1_1"
    $command.sql | Should -Match "'PO', @oid1_1"
    @($command.parameters.value) | Should -Contain '14673'
    @($archive.rows | Where-Object { $_.fields.dx_field001.Trim() -eq '06' }).fields.dx_field004.Trim() |
      Should -Contain 'EXAMPLE TERMINAL'
  }
  It 'populates the actual pending stops for the DataExchange screen' {
    $command.sql | Should -Match 'update s set cmp_name = @name1'
    $command.sql | Should -Match 'stp_address = @address1_1'
    $command.sql | Should -Match 'stp_city = @city_code1'
    $command.sql | Should -Match 'stp_departuredate = @late1'
    $command.sql | Should -Match 'stp_schdtlatest = @late1'
    $command.sql | Should -Match 'stp_timewindow = @window1'
    $command.sql | Should -Match 'stp_departuredate > s.stp_arrivaldate'
    $command.sql | Should -Match "s.stp_event = 'LUL' and rtrim\(s.stp_timewindow\) = 'Custom'"
    $command.sql | Should -Match 'created order has incomplete display stops or delivery windows'
    $command.sql | Should -Match 'rtrim\(cty_zip\) = rtrim\(@zip1\)'
    $command.sql | Should -Match 'select @city_code1 = coalesce'
    $command.sql | Should -Match "throw 50020, 'Pilot stop city is absent from TMW'"
    @($command.parameters.value) | Should -Contain '100 TERMINAL WAY'
    @($command.parameters.value) | Should -Contain 'KNOXVILLE'
    @($command.parameters | Where-Object name -eq '@window1').value | Should -Be ''
    @($command.parameters | Where-Object name -eq '@window2').value | Should -Be 'Custom'
    @($command.parameters | Where-Object name -eq '@remark').value |
      Should -Be 'PO: 10877997 WINDOW: 2312-0548'
  }
  It 'routes the created order to its division before accepting the transaction' {
    $command.sql | Should -Match "@source_date, 'DX', @billto"
    $command.sql | Should -Match 'set ord_revtype1 = @division, ord_booked_revtype1 = @division'
    $command.sql | Should -Match "rtrim\(ord_bookedby\) = 'DX'"
    $command.sql | Should -Match "throw 50023, 'could not route Pilot order to its division'"
  }
  It 'writes the DX archive in the same transaction' {
    $command.sql | Should -Match 'insert dbo.dx_Archive_header'
    $command.sql | Should -Match "@mv, '204', '', 'PILOTFEED'"
    $command.sql | Should -Match 'insert dbo.dx_Archive_detail'
    $command.sql | Should -Match 'DX archive detail count mismatch'
  }
  It 'is parameterized and does not embed Pilot data in SQL text' {
    $command.sql | Should -Not -Match '10877997|B99-UL / B99|14673|55979'
    @($command.parameters.value) | Should -Contain '10877997'
    @($command.parameters.value) | Should -Contain 'B99-UL / B99'
  }
  It 'leaves an order already in TMW as it is while what Pilot sends matches its latest document' {
    $command.sql | Should -Match 'r.ref_number = @pilot_id'
    $command.sql | Should -Match 'duplicate TMW orders exist for Pilot order ID'
    $command.sql | Should -Match "@replay_action varchar\(40\) = 'EXISTS'"
    $command.sql | Should -Match 'if @existing_fingerprint is not null and @existing_fingerprint <> @fingerprint'
    $command.sql | Should -Match '@requires_review requires_review'
    $command.sql | Should -Match 'partial Pilot order state exists'
  }
  It 'files a changed order as an update document for review and never edits its rows' {
    $existing = ($command.sql -split "`n" | Select-Object -Skip ([array]::IndexOf(($command.sql -split "`n"), '  if @existing_hdr is not null'))) -join "`n"
    $existing = $existing.Substring(0, $existing.IndexOf('    return;'))
    $existing | Should -Match "exec @update_ret = dbo.dx_update_order @existing_number, '41', 'U';"
    $existing | Should -Match "(?s)insert dbo.dx_Archive_header .* values \('dx_204', @source_name, @source_date, 'U', null, @existing_number, @existing_hdr, @existing_mov"
    $existing | Should -Match "select @update_archive, 1, null, null, null, @d1_field001, @d1_field002, @d1_field003, 'U', left\(convert\(varchar\(20\), @existing_number\)"
    $existing | Should -Match 'from @update_scope where stop_index = 1'
    $existing | Should -Match "if @commit = 1 commit transaction; else rollback transaction;"
    $existing | Should -Match "case when @commit = 1 then 'UPDATED' else 'UPDATE_VALIDATED' end"
    $existing | Should -Not -Match '(?i)\b(update|delete) (dbo\.)?(stops|freightdetail|orderheader)\b'
    $existing | Should -Not -Match 'dx_EDI_Decision_Update|dx_EDI_OrderState_Update|dx_add_neworder'
    @($command.parameters.name | Group-Object | Where-Object Count -gt 1).Count | Should -Be 0
  }
  It 'leaves a started, completed, cancelled, invoiced or consolidated order alone and says CHANGED' {
    $command.sql | Should -Match "if @existing_status in \('STD', 'CMP', 'CAN'\) or @existing_invoice = 'PPD' or \(select count\(1\) from dbo.orderheader with \(updlock, holdlock\) where mov_number = @existing_mov\) > 1"
    $command.sql | Should -Match "set @replay_action = 'CHANGED';"
  }
  It 'locks the order and its move before the gate reads them, so the order cannot move on underneath the update' {
    $lines = $command.sql -split "`n"
    $lock = [array]::FindIndex($lines, [Predicate[string]]{ param($l) $l -match 'from dbo.orderheader with \(updlock, holdlock\) where ord_hdrnumber = @existing_hdr' })
    $gate = [array]::FindIndex($lines, [Predicate[string]]{ param($l) $l -match "if @existing_status in \('STD'" })
    $update = [array]::FindIndex($lines, [Predicate[string]]{ param($l) $l -match 'dx_update_order' })
    $lock | Should -BeGreaterThan 0
    $lock | Should -BeLessThan $gate
    $gate | Should -BeLessThan $update
  }
  It 'marks each archive document with its purpose in dx_updated, as TMW''s own imports do, so the archive reader returns it' {
    $command.sql | Should -Match "dx_sourcedate, dx_updated, dx_accepted, dx_ordernumber(?s).*values \('dx_204', @source_name, @source_date, 'U', null, @existing_number"
    $command.sql | Should -Match "values \('dx_204', @source_name, @source_date, 'N', null, @ordnum"
  }
  It 'points update rows at TMW stops and freight by the Pilot item id, never by position' {
    $multiCommand.sql | Should -Match "insert @update_scope select top \(1\) 1, 1, s.stp_number, f.fgt_number from dbo.stops s join dbo.freightdetail f on f.stp_number = s.stp_number join dbo.referencenumber r on r.ref_table = 'freightdetail' and r.ref_tablekey = f.fgt_number and r.ref_type = 'PO' and r.ref_number = @oid1_1 where s.ord_hdrnumber = @existing_hdr and s.stp_event = 'LLD'"
    $multiCommand.sql | Should -Match "r.ref_number = @oid1_2 where s.ord_hdrnumber = @existing_hdr and s.stp_event = 'LLD'"
    $multiCommand.sql | Should -Match "r.ref_number = @oid2_1 where s.ord_hdrnumber = @existing_hdr and s.stp_event = 'LUL'"
    $multiCommand.sql | Should -Not -Match 'row_number\(\) over \(order by stp_sequence\)|order by fgt_sequence'
  }
  It 'keeps the new record and reference rows after an update, and notes a change TMW could not take' {
    Mock Write-Log
    $dir = Join-Path $TestDrive 'update-job'
    Set-PilotOrderCache (Join-Path $dir 'cache') 10877997 'staged' '10686900' $rawOrder ([pscustomobject]@{ old = 1 })
    $changed = $canonical | ConvertTo-Json -Depth 30 | ConvertFrom-Json
    $changed.raw.dispatchOrderItems[0].gallons = 9999
    $plan = Join-Path $dir 'plan.xml'
    Save-PilotOrderPlan -Data @($changed) -Options @{ Path = $plan }
    Mock Write-TmwOrders { @([pscustomobject]@{ ok = $true; action = 'UPDATED'; pilot_order_id = '10877997'; order_number = '10686900'; edistate = 41; order_status = 'AVL' }) }
    Send-PilotOrderPlan -Path $plan -Options @{ Settings = @{ directory = $dir; tmw = @{ connection_string = 'unused' } } }
    $kept = Get-Content (Join-Path $dir 'cache/10877997.json') -Raw | ConvertFrom-Json
    $kept.pilot.dispatchOrderItems[0].gallons | Should -Be 9999
    $kept.references.terminals.'14673'.name | Should -Be 'EXAMPLE TERMINAL'
    $kept.note | Should -BeNullOrEmpty
    Should -Invoke Write-Log -ParameterFilter { $Message -eq 'Update : 10877997: TMW order 10686900, state 41, filed for review in the EDI queue' }
    Mock Write-TmwOrders { @([pscustomobject]@{ ok = $true; action = 'CHANGED'; pilot_order_id = '10877997'; order_number = '10686900'; edistate = 20; order_status = 'STD' }) }
    Send-PilotOrderPlan -Path $plan -Options @{ Settings = @{ directory = $dir; tmw = @{ connection_string = 'unused' } } }
    $kept = Get-Content (Join-Path $dir 'cache/10877997.json') -Raw | ConvertFrom-Json
    $kept.note | Should -Be 'changed after TMW order 10686900 went STD, not filed'
    $kept.references.terminals.'14673'.name | Should -Be 'EXAMPLE TERMINAL'
    Should -Invoke Write-Log -ParameterFilter { $Message -eq 'Changed: 10877997: changed after TMW order 10686900 went STD, not filed' }
  }
  It 'retries an order until it succeeds' {
    $script:retryCount = 0
    $result = Invoke-TmwRetry -MaxAttempts 3 -DelaySeconds 0 -Operation {
      $script:retryCount++
      if ($script:retryCount -lt 3) { throw 'temporary failure' }
      [pscustomobject]@{ ok = $true }
    }
    $result.ok | Should -BeTrue
    $result.attempts | Should -Be 3
  }
  It 'keeps the archive fingerprint through the formatter handoff, so a staged order stays unchanged' {
    $path = Join-Path $TestDrive 'orders.xml'
    Save-PilotOrderPlan -Data @($canonical) -Options @{ Path = $path }
    $back = @(Import-Clixml -LiteralPath $path)[0]
    $now = [datetime]'2026-08-01T12:00:00'
    (New-DxArchivePlan $back $cfg $now).fingerprint | Should -Be (New-DxArchivePlan $canonical $cfg $now).fingerprint
    (New-TmwOrderCommand $back $cfg -Now $now).sql | Should -Be (New-TmwOrderCommand $canonical $cfg -Now $now).sql
  }
  It 'keeps the Pilot record and reference rows a staged order was staged from, and the record alone for a skip' {
    Mock Write-Log
    Mock Write-TmwOrders { @([pscustomobject]@{ ok = $true; action = 'CREATED'; pilot_order_id = '10877997'; order_number = '10686900'; edistate = 10 }) }
    $dir = Join-Path $TestDrive 'payload-job'
    $plan = Join-Path $dir 'plan.xml'
    Save-PilotOrderPlan -Data @($canonical) -Options @{ Path = $plan }
    Send-PilotOrderPlan -Path $plan -Options @{ Settings = @{ directory = $dir; tmw = @{ connection_string = 'unused' } } }
    $kept = Get-Content (Join-Path $dir 'cache/10877997.json') -Raw | ConvertFrom-Json
    $kept.state | Should -Be 'staged'
    $kept.tmw_order | Should -Be '10686900'
    $kept.pilot.dispatchOrderId | Should -Be 10877997
    $kept.pilot.dispatchOrderItems[0].wraProductLongName | Should -Be 'Bio Diesel B99'
    $kept.references.terminals.'14673'.name | Should -Be 'EXAMPLE TERMINAL'
    $kept.references.locations.'55979' | Should -Not -BeNullOrEmpty
    $kept.references.contracts.'10180'.contractName | Should -Be 'CARGILL'
    Skip-PilotOrder (Join-Path $dir 'cache') 10877998 'status 4' $rawOrder
    $skipped = Get-Content (Join-Path $dir 'cache/10877998.json') -Raw | ConvertFrom-Json
    $skipped.pilot.dispatchOrderItems[0].wraProductLongName | Should -Be 'Bio Diesel B99'
    $skipped.PSObject.Properties.Name | Should -Not -Contain 'references'
  }
  It 'keeps the record for an order TMW already had, but not the reference rows, since TMW was not built from it' {
    Mock Write-Log
    Mock Write-TmwOrders { @([pscustomobject]@{ ok = $true; action = 'EXISTS'; pilot_order_id = '10877997'; order_number = '10686900'; edistate = 10 }) }
    $changed = $canonical | ConvertTo-Json -Depth 30 | ConvertFrom-Json
    $changed.raw.dispatchOrderItems[0].gallons = 9999
    $dir = Join-Path $TestDrive 'exists-job'
    $plan = Join-Path $dir 'plan.xml'
    Save-PilotOrderPlan -Data @($changed) -Options @{ Path = $plan }
    Send-PilotOrderPlan -Path $plan -Options @{ Settings = @{ directory = $dir; tmw = @{ connection_string = 'unused' } } }
    $kept = Get-Content (Join-Path $dir 'cache/10877997.json') -Raw | ConvertFrom-Json
    $kept.state | Should -Be 'staged'
    $kept.tmw_order | Should -Be '10686900'
    $kept.pilot.dispatchOrderItems[0].gallons | Should -Be 9999
    $kept.PSObject.Properties.Name | Should -Not -Contain 'references'
  }
  It 'rewrites a skipped order only when its reason or its record changes' {
    Mock Write-Log
    $dir = Join-Path $TestDrive 'skip-record'
    Skip-PilotOrder $dir 10877997 'status 4' $rawOrder
    $first = Get-Content (Join-Path $dir '10877997.json') -Raw | ConvertFrom-Json
    $first.pilot.dispatchOrderItems[0].gallons | Should -Be 4700
    Skip-PilotOrder $dir 10877997 'status 4' $rawOrder
    (Get-Content (Join-Path $dir '10877997.json') -Raw | ConvertFrom-Json).updated_at | Should -Be $first.updated_at
    $changed = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $changed.dispatchOrderItems[0].gallons = 9999
    Skip-PilotOrder $dir 10877997 'status 4' $changed
    $second = Get-Content (Join-Path $dir '10877997.json') -Raw | ConvertFrom-Json
    $second.pilot.dispatchOrderItems[0].gallons | Should -Be 9999
    $second.pilot_hash | Should -Not -Be $first.pilot_hash
    Should -Invoke Write-Log -Times 1 -Exactly
  }
  It 'names every failing check, not only the first' {
    $raw = $rawOrder | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $raw.dispatchOrderItems[0].gallons = 0
    $raw.dispatchOrderItems[0].productCode = ''
    Get-PilotOrderSkipReason $raw | Should -Be 'no gallons on item 11888001; no productCode on item 11888001'
  }
}
}

Describe 'reference lists kept in the cache' {
  BeforeAll {
    Import-Module "$PSScriptRoot/../PilotCarrierIntegration/PilotCarrierIntegration.psd1" -Force
  }
  It 'reads each list once, then again only for an id the kept copy lacks' {
    InModuleScope PilotCarrierIntegration {
      $dir = Join-Path $TestDrive 'refcache'
      Mock Write-Log
      Mock Get-PilotLocation { @([pscustomobject]@{ locationSystemId = 1; address1 = 'a' }) }
      Mock Get-PilotTerminal { @([pscustomobject]@{ terminalId = 10 }) }
      Mock Get-PilotContract { @([pscustomobject]@{ contractSystemId = 20 }) }
      $order = { param($loc) [pscustomobject]@{ dispatchOrderItems = @([pscustomobject]@{ locationSystemId = $loc; lineOfOperationsSystemId = 10; looSystemId = 20 }) } }
      # a list kept by 0.5.0: a bare array, no read_at
      New-Item -ItemType Directory $dir -Force | Out-Null
      ConvertTo-Json -InputObject @([pscustomobject]@{ locationSystemId = 1; address1 = 'old' }) | Set-Content (Join-Path $dir 'reference-location.json')
      $first = Get-PilotReferenceData ([pscustomobject]@{}) @(& $order 1) $dir
      $first.locations['1'].address1 | Should -Be 'a'
      $null = Get-PilotReferenceData ([pscustomobject]@{}) @(& $order 1) $dir
      Should -Invoke Get-PilotLocation -Times 1 -Exactly
      Should -Invoke Get-PilotTerminal -Times 1 -Exactly
      $null = Get-PilotReferenceData ([pscustomobject]@{}) @(& $order 2) $dir
      Should -Invoke Get-PilotLocation -Times 2 -Exactly
      Should -Invoke Get-PilotTerminal -Times 1 -Exactly
    }
  }
}

Describe 'cache lifetimes' {
  BeforeAll {
    Import-Module "$PSScriptRoot/../PilotCarrierIntegration/PilotCarrierIntegration.psd1" -Force
  }
  It 'drops an order file older than keep_days, by the date inside it' {
    InModuleScope PilotCarrierIntegration {
      $job = Join-Path $TestDrive 'life-job'
      New-Item -ItemType Directory "$job/cache" -Force | Out-Null
      @{ dispatch_order_id = '1'; state = 'staged'; updated_at = [datetime]::UtcNow.AddDays(-8).ToString('o') } | ConvertTo-Json | Set-Content "$job/cache/1.json"
      @{ dispatch_order_id = '2'; state = 'staged'; updated_at = [datetime]::UtcNow.AddDays(-6).ToString('o') } | ConvertTo-Json | Set-Content "$job/cache/2.json"
      Mock Get-PilotOrder { @() }
      Mock Write-Log
      $null = Receive-PilotOrders ([pscustomobject]@{ directory = $job; poll = [pscustomobject]@{ window_days = 30 } }) ([pscustomobject]@{}) 30
      Test-Path "$job/cache/1.json" | Should -BeFalse
      Test-Path "$job/cache/2.json" | Should -BeTrue
    }
  }
  It 'drops a done BOL cache file older than keep_days when the rows are read, so a changed order can go again' {
    InModuleScope PilotCarrierIntegration {
      $dir = Join-Path $TestDrive 'bol-cache'
      New-Item -ItemType Directory $dir -Force | Out-Null
      @{ state = 'done'; sent_at = [datetime]::UtcNow.AddDays(-8).ToString('o'); hash = 'x' } | ConvertTo-Json | Set-Content "$dir/1.json"
      @{ state = 'done'; sent_at = [datetime]::UtcNow.AddDays(-1).ToString('o'); hash = 'y' } | ConvertTo-Json | Set-Content "$dir/2.json"
      Mock Invoke-Sqlcmd { @() }
      Mock Write-Log
      $null = Read-PilotBolRows @{ Tmw = @{ Query = 'select 1' }; Cache = $dir; KeepDays = 7 }
      Test-Path "$dir/1.json" | Should -BeFalse
      Test-Path "$dir/2.json" | Should -BeTrue
    }
  }
}

Describe 'the Pilot read window' {
  BeforeAll {
    Import-Module "$PSScriptRoot/../PilotCarrierIntegration/PilotCarrierIntegration.psd1" -Force
  }
  It 'starts lookback_days before today and runs window_days from the start' {
    InModuleScope PilotCarrierIntegration {
      Mock Get-PilotOrder { @() }
      Mock Write-Log
      $null = Receive-PilotOrders ([pscustomobject]@{ poll = [pscustomobject]@{ window_days = 30; lookback_days = 7 } }) ([pscustomobject]@{}) 0
      Should -Invoke Get-PilotOrder -Times 5 -Exactly
      Should -Invoke Get-PilotOrder -Times 1 -Exactly -ParameterFilter { $StartDate -eq [datetime]::Today.AddDays(-7) }
      Should -Invoke Get-PilotOrder -Times 1 -Exactly -ParameterFilter { $EndDate -eq [datetime]::Today.AddDays(23) }
    }
  }
  It 'keeps the first-seen order across overlapping ranges, including distinct items on either side' {
    InModuleScope PilotCarrierIntegration {
      Mock Get-PilotOrder {
        if ($StartDate.Day -eq 1) { [pscustomobject]@{dispatchOrderId=2} }
        [pscustomobject]@{dispatchOrderId=1}
        if ($StartDate.Day -eq 8) { [pscustomobject]@{dispatchOrderId=3} }
      }
      @(Read-PilotOrderRange @{} '2026-12-01' '2026-12-16').dispatchOrderId | Should -Be @(2,1,3)
    }
  }
  It 'emits nothing on a later <Failure>' -ForEach @(
    @{ Failure='conflict'; Expected='*conflicting*' }, @{ Failure='error'; Expected='*502*' }
  ) {
    InModuleScope PilotCarrierIntegration -Parameters @{ Failure=$Failure; Expected=$Expected } {
      param($Failure, $Expected)
      Mock Get-PilotOrder {
        if ($StartDate.Day -eq 8 -and $Failure -eq 'error') { throw '502' }
        [pscustomobject]@{dispatchOrderId=1; dispatchOrderItems=@(@{gallons=$StartDate.Day})}
      }
      $seen = [Collections.Generic.List[object]]::new()
      { Read-PilotOrderRange @{} '2026-12-01' '2026-12-16' | ForEach-Object { $seen.Add($_) } } | Should -Throw $Expected
      $seen.Count | Should -Be 0
    }
  }
}

Describe 'worker import' {
  It 'points the TMW workers at the module manifest, not the Orders folder' {
    $path = & (Get-Module PilotCarrierIntegration) { $script:ModuleManifest }
    $path | Should -Be (Join-Path (Get-Module PilotCarrierIntegration).ModuleBase 'PilotCarrierIntegration.psd1')
    Test-Path -LiteralPath $path | Should -BeTrue
  }
}
