BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot '..\src\Chocolatey-AU.psd1') -Force
}

Describe 'Legacy Get-Version scenarios' -Tag LegacyParity {
    InModuleScope Chocolatey-AU {
        It 'converts a strict version, including prerelease and build metadata' {
            $result = ConvertTo-AUVersionData '1.2.3.4-beta1+xyz001'
            $result.Number | Should -Be ([version] '1.2.3.4')
            $result.Prerelease | Should -BeExactly 'beta1'
            $result.Metadata | Should -BeExactly 'xyz001'
            $result.Text | Should -BeExactly '1.2.3.4-beta1+xyz001'
            $result.Number.ToString(2) | Should -BeExactly '1.2'
            $result.Number.ToString() | Should -BeExactly '1.2.3.4'
        }

        It 'does not convert non-strict version <Value>' -ForEach @(
            @{ Value = '1.2.3.4a' }
            @{ Value = 'v1.2.3.4-beta.1+xyz.001' }
        ) {
            { ConvertTo-AUVersionData $Value } | Should -Throw '*Invalid version*'
        }

        It 'parses a non-strict version into the new string return contract' {
            $result = Get-Version 'v1.2.3.4beta1+xyz001'
            $result | Should -BeOfType ([string])
            $result | Should -BeExactly '1.2.3.4-beta1+xyz001'
        }

        It 'compares <A> against <B> with ordering <ExpectedResult> in both directions' -ForEach @(
            @{ A = '1.9.0'; B = '1.9.0'; ExpectedResult = 0 }
            @{ A = '1.9.0'; B = '1.10.0'; ExpectedResult = -1 }
            @{ A = '1.10.0'; B = '1.11.0'; ExpectedResult = -1 }
            @{ A = '1.0.0'; B = '2.0.0'; ExpectedResult = -1 }
            @{ A = '2.0.0'; B = '2.1.0'; ExpectedResult = -1 }
            @{ A = '2.1.0'; B = '2.1.1'; ExpectedResult = -1 }
            @{ A = '1.0.0-alpha'; B = '1.0.0-alpha'; ExpectedResult = 0 }
            @{ A = '1.0.0-alpha'; B = '1.0.0'; ExpectedResult = -1 }
            @{ A = '1.0.0-alpha1'; B = '1.0.0-alpha1'; ExpectedResult = 0 }
            @{ A = '1.0.0-alpha'; B = '1.0.0-alpha1'; ExpectedResult = -1 }
            @{ A = '1.0.0-alpha1'; B = '1.0.0-alphabeta'; ExpectedResult = -1 }
            @{ A = '1.0.0-alphabeta'; B = '1.0.0-beta'; ExpectedResult = -1 }
            @{ A = '1.0.0-beta'; B = '1.0.0-beta2'; ExpectedResult = -1 }
            @{ A = '1.0.0-beta2'; B = '1.0.0-rc1'; ExpectedResult = -1 }
            @{ A = '1.0.0-rc1'; B = '1.0.0'; ExpectedResult = -1 }
            @{ A = '1.0.0'; B = '1.0.0+1'; ExpectedResult = 0 }
            @{ A = '1.0.0+1'; B = '1.0.0+2'; ExpectedResult = 0 }
            @{ A = '1.0.0-alpha'; B = '1.0.0-alpha+1'; ExpectedResult = 0 }
            @{ A = '1.0.0-alpha+1'; B = '1.0.0-alpha+2'; ExpectedResult = 0 }
        ) {
            [Math]::Sign((Compare-AUVersion -Left $A -Right $B)) | Should -Be $ExpectedResult
            [Math]::Sign((Compare-AUVersion -Left $B -Right $A)) | Should -Be (-$ExpectedResult)
        }

        It 'converts supported value type <Kind>' -ForEach @(
            @{ Kind = 'string'; Value = '1.2'; Expected = '1.2' }
            @{ Kind = 'string with metadata'; Value = '1.2-beta+003'; Expected = '1.2-beta+003' }
            @{ Kind = 'Get-Version result'; Value = '1.2'; Expected = '1.2' }
            @{ Kind = 'Get-Version result with metadata'; Value = '1.2-beta+003'; Expected = '1.2-beta+003' }
            @{ Kind = 'System.Version'; Value = [version] '1.2'; Expected = '1.2' }
            @{ Kind = 'regex group'; Value = [regex]::Match('1.2', '^(.+)$').Groups[1]; Expected = '1.2' }
            @{ Kind = 'regex group with metadata'; Value = [regex]::Match('1.2-beta+003', '^(.+)$').Groups[1]; Expected = '1.2-beta+003' }
        ) {
            if ($Kind -like 'Get-Version*') {
                $Value = Get-Version $Value
            }
            (ConvertTo-AUVersionData -Version $Value).Text | Should -BeExactly $Expected
        }

        It 'does not convert SemVer v2 <Value>' -ForEach @(
            @{ Value = '1.2-beta.3' }
            @{ Value = '1.2+xyz.4' }
            @{ Value = '1.2-beta.3+xyz.4' }
        ) {
            { ConvertTo-AUVersionData $Value } | Should -Throw '*Invalid version*'
        }

        It 'parses legacy download URL or text <Value>' -ForEach @(
            @{ Expected = '5.4.9'; Delimiter = '-'; Value = 'http://dl.airserver.com/pc32/AirServer-5.4.9-x86.msi' }
            @{ Expected = '1.24.0-beta2'; Value = 'https://github.com/atom/atom/releases/download/v1.24.0-beta2/AtomSetup.exe' }
            @{ Expected = '2.4.0.24-beta'; Value = 'https://github.com/gurnec/HashCheck/releases/download/v2.4.0.24-beta/HashCheckSetup-v2.4.0.24-beta.exe' }
            @{ Expected = '2.0.9'; Value = 'http://www.ltr-data.se/files/imdiskinst_2.0.9.exe' }
            @{ Expected = '17.6'; Delimiter = '-'; Value = 'http://mirrors.kodi.tv/releases/windows/win32/kodi-17.6-Krypton-x86.exe' }
            @{ Expected = '0.70.2'; Value = 'https://github.com/Nevcairiel/LAVFilters/releases/download/0.70.2/LAVFilters-0.70.2-Installer.exe' }
            @{ Expected = '2.2.0-1'; Value = 'https://files.kde.org/marble/downloads/windows/Marble-setup_2.2.0-1_x64.exe' }
            @{ Expected = '2.3.2'; Value = 'https://github.com/sabnzbd/sabnzbd/releases/download/2.3.2/SABnzbd-2.3.2-win-setup.exe' }
            @{ Expected = '1.9'; Delimiter = '-'; Value = 'http://download.serviio.org/releases/serviio-1.9-win-setup.exe' }
            @{ Expected = '0.17.0'; Value = 'https://github.com/Stellarium/stellarium/releases/download/v0.17.0/stellarium-0.17.0-win32.exe' }
            @{ Expected = '5.24.3.1'; Value = 'http://strawberryperl.com/download/5.24.3.1/strawberry-perl-5.24.3.1-32bit.msi' }
            @{ Expected = '3.5.4'; Value = 'https://github.com/SubtitleEdit/subtitleedit/releases/download/3.5.4/SubtitleEdit-3.5.4-Setup.zip' }
            @{ Expected = '1.2.3-beta4'; Value = 'v 1.2.3 beta 4' }
            @{ Expected = '1.2.3-beta3'; Value = 'Last version: 1.2.3 beta 3.' }
        ) {
            $parameters = @{ Version = $Value }
            if ($_.ContainsKey('Delimiter')) {
                $parameters.Delimiter = $_.Delimiter
            }
            Get-Version @parameters | Should -BeExactly $Expected
        }
    }
}
