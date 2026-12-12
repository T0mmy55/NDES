<#
.SYNOPSIS
    Deploys and configures the Contoso Enterprise Subordinate CA.

.DESCRIPTION
    Automates the installation and configuration of an Enterprise
    Subordinate Certification Authority dedicated to NDES certificate
    issuance.

    Deployment is divided into two phases:

    Phase 1:
      - Prepare PKI directories
      - Install AD CS
      - Configure Enterprise Subordinate CA
      - Generate and archive certificate request

    Phase 2:
      - Install Root CA-signed subordinate CA certificate
      - Configure CA validity and CRL settings
      - Configure AIA and CDP publication locations
      - Restart Certificate Services
      - Publish CA certificate and CRL
      - Validate CA configuration

.NOTES
    Author  : Othmane Ennebet
    Role    : Senior Cloud & Security Architect
    Version : 2.0
    Date    : December 2026

    CA Name : TectocloudNDESIssuingCA
    CA Type : Enterprise Subordinate CA

.REQUIREMENTS
    - Windows Server with AD CS support
    - Domain-joined server
    - Elevated PowerShell session
    - Appropriate Enterprise Admin / AD CS permissions
    - Existing Offline Root CA
    - Network access to the PKI publication repository

.EXAMPLE
    .\Deploy-SubCA.ps1 -Phase 1

.EXAMPLE
    .\Deploy-SubCA.ps1 -Phase 2
#>

param(
    [Parameter(Mandatory)]
    [ValidateSet(1,2)]
    [int]$Phase
)

# =====================================================================
# GLOBAL CONFIGURATION
# =====================================================================

$ErrorActionPreference = "Stop"

$CAName       = "TectocloudNDESIssuingCA"
$CAType       = "EnterpriseSubordinateCA"
$CryptoProvider = "RSA#Microsoft Software Key Storage Provider"

$KeyLength    = 4096
$HashAlgorithm = "SHA256"

$CertDataPath = "C:\CertData"
$RequestPath  = "$CertDataPath\Requests"
$RequestFile  = "$RequestPath\$CAName.req"
$IssuedCert   = "$CertDataPath\$CAName.cer"

$CertEnrollPath = "$env:windir\System32\CertSrv\CertEnroll"

$PKIWebURL    = "http://pki2.contoso.com/certdata"
$PKIShare     = "\\C-webcrl01.contoso.com\certdata"

# =====================================================================
# HELPER FUNCTIONS
# =====================================================================

function Write-Step {
    param([string]$Message)

    Write-Host ""
    Write-Host "=> $Message" -ForegroundColor Green
}

function Write-Info {
    param([string]$Message)

    Write-Host "[INFO] $Message" -ForegroundColor Cyan
}

function Write-Success {
    param([string]$Message)

    Write-Host "[OK] $Message" -ForegroundColor Green
}

function Assert-Administrator {

    $Identity = [Security.Principal.WindowsIdentity]::GetCurrent()

    $Principal = New-Object Security.Principal.WindowsPrincipal($Identity)

    if (-not $Principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )) {
        throw "Run this script from an elevated PowerShell session."
    }
}

function Invoke-Certutil {

    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    & certutil.exe @Arguments

    if ($LASTEXITCODE -ne 0) {
        throw "certutil failed: $($Arguments -join ' ')"
    }
}

# =====================================================================
# INITIAL VALIDATION
# =====================================================================

Assert-Administrator

Import-Module ServerManager


Write-Host ""
Write-Host "=============================================================="
Write-Host " CONTOSO ENTERPRISE SUBORDINATE CA DEPLOYMENT"
Write-Host "=============================================================="
Write-Host " CA Name : $CAName"
Write-Host " Phase   : $Phase"
Write-Host "=============================================================="

# =====================================================================
# PHASE 1 - INSTALLATION AND CERTIFICATE REQUEST
# =====================================================================

if ($Phase -eq 1) {

    # -----------------------------------------------------------------
    # STEP 1 - Prepare PKI directories
    # -----------------------------------------------------------------

    Write-Step "Preparing PKI directories"

    foreach ($Path in @($CertDataPath, $RequestPath)) {

        if (-not (Test-Path $Path)) {

            New-Item `
                -Path $Path `
                -ItemType Directory `
                -Force | Out-Null

            Write-Success "Created: $Path"
        }
        else {
            Write-Info "Already exists: $Path"
        }
    }

    # -----------------------------------------------------------------
    # STEP 2 - Install AD CS role
    # -----------------------------------------------------------------

    Write-Step "Installing Active Directory Certificate Services"

    $Feature = Get-WindowsFeature ADCS-Cert-Authority

    if (-not $Feature.Installed) {

        $Result = Install-WindowsFeature `
            ADCS-Cert-Authority `
            -IncludeManagementTools

        if (-not $Result.Success) {
            throw "AD CS role installation failed."
        }

        if ($Result.RestartNeeded -eq "Yes") {
            throw "A server restart is required. Restart and rerun Phase 1."
        }

        Write-Success "AD CS role installed."
    }
    else {
        Write-Info "AD CS role already installed."
    }

    # -----------------------------------------------------------------
    # STEP 3 - Configure Enterprise Subordinate CA
    # -----------------------------------------------------------------

    Write-Step "Configuring Enterprise Subordinate CA"

    $ExistingCA = Get-ItemProperty `
        "HKLM:\SYSTEM\CurrentControlSet\Services\CertSvc\Configuration" `
        -ErrorAction SilentlyContinue

    if ($ExistingCA -and $ExistingCA.Active) {

        if ($ExistingCA.Active -ne $CAName) {
            throw "A different CA is already configured: $($ExistingCA.Active)"
        }

        Write-Info "CA configuration already exists."
    }
    else {

        Install-AdcsCertificationAuthority `
            -CAType $CAType `
            -CACommonName $CAName `
            -CryptoProviderName $CryptoProvider `
            -KeyLength $KeyLength `
            -HashAlgorithmName $HashAlgorithm `
            -DatabaseDirectory $CertDataPath `
            -LogDirectory $CertDataPath `
            -OutputCertRequestFile $RequestFile `
            -Force

        Write-Success "Subordinate CA configuration completed."
    }

    # -----------------------------------------------------------------
    # STEP 4 - Verify certificate request
    # -----------------------------------------------------------------

    Write-Step "Verifying certificate request"

    if (-not (Test-Path $RequestFile)) {

        Write-Warning "Expected request file not found: $RequestFile"

        Write-Info "Check the CA installation output for the generated request."
    }
    else {

        Write-Success "Certificate request: $RequestFile"

        Invoke-Certutil -Arguments @(
            "-dump",
            $RequestFile
        )
    }

    # -----------------------------------------------------------------
    # PHASE 1 SUMMARY
    # -----------------------------------------------------------------

    Write-Host ""
    Write-Host "==============================================================" -ForegroundColor Yellow
    Write-Host " PHASE 1 COMPLETED - MANUAL ACTION REQUIRED" -ForegroundColor Yellow
    Write-Host "=============================================================="

    Write-Host ""
    Write-Host "1. Transfer the subordinate CA request to the Offline Root CA."
    Write-Host "2. Submit and issue the subordinate CA certificate."
    Write-Host "3. Transfer the issued certificate back to this server."
    Write-Host "4. Save the certificate as:"
    Write-Host "   $IssuedCert"
    Write-Host ""
    Write-Host "5. Execute Phase 2:"
    Write-Host "   .\Deploy-SubCA.ps1 -Phase 2"
    Write-Host ""

    Write-Host "=============================================================="

    return
}

# =====================================================================
# PHASE 2 - CERTIFICATE INSTALLATION AND CA CONFIGURATION
# =====================================================================

if ($Phase -eq 2) {

    # -----------------------------------------------------------------
    # STEP 5 - Verify signed CA certificate
    # -----------------------------------------------------------------

    Write-Step "Verifying issued subordinate CA certificate"

    if (-not (Test-Path $IssuedCert)) {
        throw "Issued CA certificate not found: $IssuedCert"
    }

    Write-Success "Issued CA certificate found."

    # -----------------------------------------------------------------
    # STEP 6 - Install subordinate CA certificate
    # -----------------------------------------------------------------

    Write-Step "Installing subordinate CA certificate"

    Invoke-Certutil -Arguments @(
        "-installcert",
        $IssuedCert
    )

    Write-Success "Subordinate CA certificate installed."

    # -----------------------------------------------------------------
    # STEP 7 - Configure CA validity and CRL settings
    # -----------------------------------------------------------------

    Write-Step "Configuring CA validity and CRL settings"

    $CASettings = [ordered]@{

        "CA\CRLPeriodUnits"         = "4"
        "CA\CRLPeriod"              = "Days"

        "CA\CRLDeltaPeriodUnits"    = "1"
        "CA\CRLDeltaPeriod"         = "Days"

        "CA\CRLOverlapUnits"        = "4"
        "CA\CRLOverlapPeriod"       = "Days"

        "CA\CRLDeltaOverlapUnits"   = "1"
        "CA\CRLDeltaOverlapPeriod"  = "Days"

        "CA\ValidityPeriodUnits"    = "2"
        "CA\ValidityPeriod"         = "Years"

        "CA\AuditFilter"            = "127"
    }

    foreach ($Setting in $CASettings.GetEnumerator()) {

        Invoke-Certutil -Arguments @(
            "-setreg",
            $Setting.Key,
            $Setting.Value
        )
    }

    Write-Success "CA validity, CRL and audit settings configured."

    # -----------------------------------------------------------------
    # STEP 8 - Configure AIA publication locations
    # -----------------------------------------------------------------

    Write-Step "Configuring Authority Information Access (AIA)"

    $AIA = @(
        "1:$CertEnrollPath\%3%4.crt"
        "2:$PKIWebURL/%3%4.crt"
        "2:ldap:///CN=%7,CN=AIA,CN=Public Key Services,CN=Services,%6%11"
    )

    $CARegistryPath = "HKLM:\SYSTEM\CurrentControlSet\Services\CertSvc\Configuration\$CAName"

    Set-ItemProperty `
        -Path $CARegistryPath `
        -Name CACertPublicationURLs `
        -Value $AIA

    Write-Success "AIA publication locations configured."

    # -----------------------------------------------------------------
    # STEP 9 - Configure CDP publication locations
    # -----------------------------------------------------------------

    Write-Step "Configuring CRL Distribution Points (CDP)"

    $CDP = @(
        "65:$CertEnrollPath\%3%8%9.crl"
        "6:$PKIWebURL/%3%8%9.crl"
        "79:ldap:///CN=%7%8,CN=$CAName,CN=CDP,CN=Public Key Services,CN=Services,%6%10"
        "65:file://\\C-webcrl01.contoso.com\certdata\%3%8%9.crl"
    )

    Set-ItemProperty `
        -Path $CARegistryPath `
        -Name CRLPublicationURLs `
        -Value $CDP

    Write-Success "CDP publication locations configured."

    # -----------------------------------------------------------------
    # STEP 10 - Start or restart Certificate Services
    # -----------------------------------------------------------------

    Write-Step "Applying CA configuration"

    $Service = Get-Service CertSvc -ErrorAction Stop

    if ($Service.Status -eq "Running") {

        Restart-Service CertSvc -Force
    }
    else {

        Start-Service CertSvc
    }

    (Get-Service CertSvc).WaitForStatus(
        "Running",
        [TimeSpan]::FromSeconds(60)
    )

    Write-Success "Certificate Services running."



    # -----------------------------------------------------------------
    # STEP 11 - Publish CA certificate and CRL
    # -----------------------------------------------------------------

    Write-Step "Publishing CA certificate and CRL"
<#
    if (-not (Test-Path $PKIShare)) {
        throw "PKI publication share is unavailable: $PKIShare"
    }
#>
    $CACertificates = Get-ChildItem `
        -Path $CertEnrollPath `
        -Filter "*.crt" `
        -File

    $CRLFiles = Get-ChildItem `
        -Path $CertEnrollPath `
        -Filter "*.crl" `
        -File

    foreach ($File in @($CACertificates) + @($CRLFiles)) {

        Copy-Item `
            -Path $File.FullName `
            -Destination $PKIShare `
            -Force

        Write-Success "Published: $($File.Name)"
    }

    # -----------------------------------------------------------------
    # STEP 12 - Publish CRL to Active Directory
    # -----------------------------------------------------------------

    Write-Step "Publishing CRL to Active Directory"



certutil -f -dspublish `
    C:\Windows\System32\CertSrv\CertEnroll\TectocloudNDESIssuingCA.crl `
    TectocloudCorporatePKI


    #Write-Success "CRL publication command completed."

    # -----------------------------------------------------------------
    # STEP 13 - Validate CA configuration
    # -----------------------------------------------------------------

    Write-Step "Validating Certification Authority"

    Get-Service CertSvc |
        Format-Table Name, Status, StartType -AutoSize
    
Write-Step "Validating AIA & CRL"
	certutil -getreg CA\CACertPublicationURLs
	certutil -getreg CA\CRLPublicationURLs

    # -----------------------------------------------------------------
    # STEP 14 - Generate a test certificate
    # -----------------------------------------------------------------
	#certreq -new C:\temp\certreq.inf C:\temp\cert.csr
	#certreq -submit -config "N-SUBCA01.contoso.com\TectocloudNDESIssuingCA" C:\temp\certreq.inf C:\temp\TestComputer-Certificate.cer

    # -------------------------------------------------------------------------------------
    # STEP 15 - Create GMSA account dedicated for NDES KerberosEncryptionType AES128,AES256
    # -------------------------------------------------------------------------------------


	#New-ADServiceAccount -name NDES01gMSA -DNSHostName NDES01.contoso.com -ServicePrincipalNames http/NDES01.contoso.com
	#Set-ADServiceAccount -Identity NDES01gMSA -PrincipalsAllowedToRetrieveManagedPassword N-NDES00$
	#Set-ADServiceAccount -Identity NDES01gMSA -KerberosEncryptionType AES128,AES256

    # -----------------------------------------------------------------
    # DEPLOYMENT SUMMARY
    # -----------------------------------------------------------------

    Write-Host ""
    Write-Host "==============================================================" -ForegroundColor Green
    Write-Host " CONTOSO SUBORDINATE CA DEPLOYMENT SUMMARY" -ForegroundColor Green
    Write-Host "=============================================================="

    Write-Host ""
    Write-Host "CA Name          : $CAName"
    Write-Host "CA Type          : $CAType"
    Write-Host "Crypto Provider  : $CryptoProvider"
    Write-Host "Key Length       : $KeyLength"
    Write-Host "Hash Algorithm   : $HashAlgorithm"
    Write-Host "Database Path    : $CertDataPath"
    Write-Host "Request Path     : $RequestPath"
    Write-Host "PKI Repository   : $PKIShare"
    Write-Host ""
    Write-Host "Deployment Status: Configuration completed"
    Write-Host ""
    Write-Host "=============================================================="
}


