#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'infos\secrets') -Force | Out-Null
    foreach ($f in 'Core\Logging.ps1', 'Core\Config.ps1', 'Core\Preflight.ps1') { . (Join-Path $script:Root "src\$f") }
    foreach ($name in 'Get-ADDomain', 'Get-ADObject', 'Get-ADGroup', 'Get-ADUser', 'Get-ADOrganizationalUnit', 'Get-ADOptionalFeature') { Set-Item -Path "function:global:$name" -Value { param($Identity, $Filter, $ErrorAction, $Server) } }
    function script:New-Config {
        [pscustomobject]@{
            domain = [pscustomobject]@{ dnsName = 'corp.example.com' }
            ou = [pscustomobject]@{ employees = 'OU=E,DC=corp'; disabledEmployees = 'OU=D,DC=corp'; computers = 'OU=C,DC=corp'; disabledComputers = 'OU=DC,DC=corp' }
            access = [pscustomobject]@{ adminGroup = 'IT'; protectedGroups = @('Domain Admins'); readOnlyGroup = '' }
            onboarding = [pscustomobject]@{ enabled = $false }
            integrations = [pscustomobject]@{}
            safety = [pscustomobject]@{ dryRun = $true }
        }
    }
    function script:Status($results, $name) { ($results | Where-Object { $_.Name -eq $name } | Select-Object -First 1).Status }
}
AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'Test-ITCoreSetup' {
    Context 'without the ActiveDirectory module' {
        It 'fails once, says how to install it, and skips the directory checks' {
            Mock Get-Module { $null }
            $r = @(Test-ITCoreSetup -Config (New-Config))
            (Status $r 'ActiveDirectory module (RSAT)') | Should -Be 'Fail'
            ($r | Where-Object { $_.Name -like 'ou.*' }).Count | Should -Be 0
            ($r | Where-Object { $_.Name -like 'ActiveDirectory*' }).Fix | Should -Match 'Add-WindowsCapability'
        }
    }
    Context 'with a healthy directory' {
        BeforeEach {
            Mock Get-Module { [pscustomobject]@{ Name = 'ActiveDirectory' } }
            Mock Get-ADDomain { [pscustomobject]@{ DNSRoot = 'corp.example.com' } }
            Mock Get-ADObject { [pscustomobject]@{ DistinguishedName = $Identity } }
            Mock Get-ADGroup { [pscustomobject]@{ Name = 'x' } }
        }
        It 'passes everything and reports the mode' {
            $r = @(Test-ITCoreSetup -Config (New-Config))
            @($r | Where-Object { $_.Status -in 'Fail', 'Warn' }).Count | Should -Be 0
            (Status $r 'ou.employees') | Should -Be 'Pass'
            (Status $r "Group 'IT'") | Should -Be 'Pass'
            (Status $r 'Dry-run') | Should -Be 'Info'
        }
        It 'fails a missing OU and names it' {
            Mock Get-ADObject { if ($Identity -eq 'OU=D,DC=corp') { throw 'not found' } else { [pscustomobject]@{} } }
            $r = @(Test-ITCoreSetup -Config (New-Config))
            (Status $r 'ou.disabledEmployees') | Should -Be 'Fail'
            (Status $r 'ou.employees') | Should -Be 'Pass'
            ($r | Where-Object { $_.Name -eq 'ou.disabledEmployees' }).Detail | Should -Match 'OU=D,DC=corp'
        }
        It 'fails a group that does not exist' {
            Mock Get-ADGroup { if ($Filter.ToString() -match 'Name') { @() } }
            $r = @(Test-ITCoreSetup -Config (New-Config))
            (Status $r "Group 'IT'") | Should -Be 'Fail'
        }
        It 'warns when the domain differs from the configuration' {
            Mock Get-ADDomain { [pscustomobject]@{ DNSRoot = 'other.example.com' } }
            (Status @(Test-ITCoreSetup -Config (New-Config)) 'Domain name in the configuration') | Should -Be 'Warn'
        }
        It 'fails everything that needs a domain when none can be reached' {
            Mock Get-ADDomain { throw 'no DC' }
            $r = @(Test-ITCoreSetup -Config (New-Config))
            (Status $r 'Domain reachable') | Should -Be 'Fail'
            ($r | Where-Object { $_.Name -like 'ou.*' }).Count | Should -Be 0
        }
        It 'checks the onboarding groups and managers only when onboarding is on' {
            $cfg = New-Config
            $cfg.onboarding = [pscustomobject]@{
                enabled = $true; groupContainer = 'CN=Users,DC=corp'
                countries = @([pscustomobject]@{ name = 'Mexico'; groupName = 'MX-Employees' }, [pscustomobject]@{ name = 'Chile'; groupName = 'CL-Employees' })
                departments = @([pscustomobject]@{ code = 'IT'; managers = @('Ana Boss', 'Ghost Man') })
            }
            Mock Get-ADObject { if ($Identity -like 'CN=CL-Employees*') { throw 'missing' } else { [pscustomobject]@{} } }
            Mock Get-ADUser { if ($Filter.ToString() -match 'Name') { @([pscustomobject]@{ Name = 'x' }) } }
            $r = @(Test-ITCoreSetup -Config $cfg)
            (Status $r 'onboarding.groupContainer') | Should -Be 'Pass'
            (Status $r 'Group of Mexico') | Should -Be 'Pass'
            (Status $r 'Group of Chile') | Should -Be 'Fail'
            (Status $r 'Manager Ana Boss (IT)') | Should -Be 'Pass'
            (Status (@(Test-ITCoreSetup -Config (New-Config))) 'onboarding.groupContainer') | Should -BeNullOrEmpty
        }
        It 'checks the delegated group, each distinct OU and the enabled forest Recycle Bin' {
            $cfg = New-Config
            $cfg.access | Add-Member -NotePropertyName delegated -NotePropertyValue ([pscustomobject]@{
                group = 'Helpdesk'; rules = @([pscustomobject]@{ ou = 'OU=Support,DC=corp' }, [pscustomobject]@{ ou = 'OU=Support,DC=corp' })
            })
            $cfg.access | Add-Member -NotePropertyName recycleBinEnabled -NotePropertyValue $true
            Mock Get-ADOrganizationalUnit { throw 'OU not found' }
            Mock Get-ADOptionalFeature { [pscustomobject]@{ EnabledScopes = @('Configuration') } }
            $r = @(Test-ITCoreSetup -Config $cfg)
            (Status $r "Delegated support group 'Helpdesk'") | Should -Be 'Pass'
            (Status $r 'OU=Support,DC=corp') | Should -Be 'Fail'
            (Status $r 'Active Directory Recycle Bin') | Should -Be 'Pass'
            Should -Invoke Get-ADOrganizationalUnit -Times 1 -Exactly -ParameterFilter { $Server -eq 'corp.example.com' }
        }
        It 'checks independent audit controllers and reports an unavailable Exchange prerequisite' {
            $cfg = New-Config
            $cfg | Add-Member -NotePropertyName reports -NotePropertyValue ([pscustomobject]@{ auditDomainControllers = @('dc01.example.test', 'dc02.example.test') })
            $cfg.integrations | Add-Member -NotePropertyName office365 -NotePropertyValue ([pscustomobject]@{
                enabled = $true; offboardingMailbox = [pscustomobject]@{ enabled = $true }
            })
            Mock Get-WinEvent { Write-Error -ErrorId 'NoMatchingEventsFound' -Message 'Empty' -ErrorAction Stop }
            Mock Get-WinEvent { throw 'Access denied' } -ParameterFilter { $ComputerName -eq 'dc02.example.test' }
            Mock Get-Module { [pscustomobject]@{ Version = [version]'2.0' } } -ParameterFilter { $Name -eq 'ExchangeOnlineManagement' }
            $r = @(Test-ITCoreSetup -Config $cfg)
            (Status $r 'Security log on dc01.example.test') | Should -Be 'Pass'
            (Status $r 'Security log on dc02.example.test') | Should -Be 'Fail'
            (Status $r 'Exchange Online PowerShell') | Should -Be 'Fail'
        }
    }
    Context 'secrets of the integrations' {
        BeforeEach { Mock Get-Module { $null } }
        It 'lists only what enabled integrations need' {
            $cfg = New-Config
            $cfg.integrations = [pscustomobject]@{
                redmine = [pscustomobject]@{ enabled = $true; secret = 'redmine-key' }
                slack = [pscustomobject]@{ enabled = $true; mode = 'scim'; secret = 'slack-token' }
                firewalls = [pscustomobject]@{ enabled = $false; hosts = @([pscustomobject]@{ name = 'fw'; secret = 'fw-key' }) }
            }
            $names = @(Get-ITCoreRequiredSecrets -Config $cfg).Name
            $names | Should -Contain 'redmine-key'
            $names | Should -Contain 'slack-token'
            $names | Should -Not -Contain 'fw-key'
            @(Get-ITCoreRequiredSecrets -Config (New-Config)).Count | Should -Be 0
        }
        It 'fails a missing secret and passes a stored one' {
            $cfg = New-Config
            $cfg.integrations = [pscustomobject]@{ redmine = [pscustomobject]@{ enabled = $true; secret = 'redmine-key' } }
            $r = @(Test-ITCoreSetup -Config $cfg)
            (Status $r 'Redmine API key') | Should -Be 'Fail'
            Set-ITCoreSecret -Name 'redmine-key' -Value (ConvertTo-SecureString 'abc' -AsPlainText -Force)
            (Status @(Test-ITCoreSetup -Config $cfg) 'Redmine API key') | Should -Be 'Pass'
        }
    }
}
Describe 'Format-ITCoreSetupReport' {
    It 'prints a line per check, the fix for failures and a summary' {
        $r = @(
            [pscustomobject]@{ Group = 'Directory'; Name = 'Domain'; Status = 'Pass'; Detail = 'corp.x'; Fix = '' },
            [pscustomobject]@{ Group = 'Groups'; Name = "Group 'IT'"; Status = 'Fail'; Detail = 'Not found'; Fix = 'Create it' },
            [pscustomobject]@{ Group = 'Groups'; Name = 'Other'; Status = 'Warn'; Detail = ''; Fix = 'Look at it' }
        )
        $text = Format-ITCoreSetupReport -Results $r
        $text | Should -Match '\[ OK \] Domain - corp\.x'
        $text | Should -Match '\[FAIL\] Group ''IT'' - Not found'
        $text | Should -Match '-> Create it'
        $text | Should -Match 'Result: 1 failed, 1 warning\(s\), 1 passed\.'
    }
}
