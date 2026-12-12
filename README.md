# Enterprise Subordinate CA Deployment

PowerShell deployment script for the **TectocloudNDESIssuingCA** Enterprise Subordinate Certification Authority, intended to support NDES certificate issuance in a Contoso Active Directory environment, OS windows 2022 Server

**Author:** Othmane Ennebet  
**Role:** Senior Cloud & Security Architect  
**Script version:** 2.0 (December 2026)

## Overview

`Deploy-SubCA.ps1` uses two phases:

- **Phase 1:** Prepare directories, install the AD CS Certification Authority role, configure the Enterprise Subordinate CA, and generate a certificate signing request (CSR).
- **Phase 2:** Install the Root CA-issued subordinate CA certificate, configure CA registry settings and AIA/CDP locations, start Certificate Services, copy available CA certificate and CRL files to the publication share, and display validation information.

An existing offline Root CA must sign the CSR between phases.

## Prerequisites

- Domain-joined Windows Server supporting Active Directory Certificate Services (AD CS).
- Elevated Windows PowerShell session with the necessary local and Active Directory permissions.
- Existing offline Root CA capable of issuing a subordinate CA certificate.
- Access to the PKI publication share and appropriate write permissions.
- DNS and HTTP publication infrastructure for the configured AIA/CDP endpoints.
- Review CA policy, certificate templates, CRL schedules, and publication flags before production deployment.

> **Important:** Run this on the intended CA server. AD CS installation and configuration change server state. Back up the server and PKI configuration according to your operational procedures.

## Configuration

The following values are defined near the beginning of the script and should be reviewed before execution.

| Setting | Script value |
| --- | --- |
| CA name | `TectocloudNDESIssuingCA` |
| CA type | `EnterpriseSubordinateCA` |
| Cryptographic provider | `RSA#Microsoft Software Key Storage Provider` |
| Key length | `4096` |
| Hash algorithm | `SHA256` |
| CA data directory | `C:\CertData` |
| CSR directory | `C:\CertData\Requests` |
| CSR file | `C:\CertData\Requests\TectocloudNDESIssuingCA.req` |
| Expected issued certificate | `C:\CertData\TectocloudNDESIssuingCA.cer` |
| CA enrollment directory | `%windir%\System32\CertSrv\CertEnroll` |
| HTTP publication base | `http://pki2.contoso.com/certdata` |
| Publication share | `\\C-webcrl01.contoso.com\certdata` |

### Configured CA policy values

- Issued-certificate validity: **2 years** (subject to certificate templates and CA policy).
- Base CRL period: **4 days**.
- Delta CRL period: **1 day**.
- Base CRL overlap: **4 days**.
- Delta CRL overlap: **1 day**.
- CA audit filter: **127**.

These values do **not** determine the validity of the subordinate CA certificate itself; that is set by the issuing Root CA. Review CRL overlap and AIA/CDP publication flags for your PKI design.

## Deployment

### Phase 1: Install CA and generate CSR

From an elevated Windows PowerShell session on the intended subordinate CA:

```powershell
.\Deploy-EnterpriseNDES_SUBCA01.ps1 -Phase 1
```

The script:

1. Checks for administrative privileges.
2. Creates the PKI data and request directories if needed.
3. Installs the `ADCS-Cert-Authority` Windows feature if missing.
4. Configures the Enterprise Subordinate CA unless the expected CA configuration already exists.
5. Checks for the CSR and displays its details with `certutil -dump` if found.

**Expected CSR:**

```text
C:\CertData\Requests\TectocloudNDESIssuingCA.req
```

If the CSR is not found, the current script warns but does not fail. Verify the AD CS installation output before continuing.

### Manual step: Sign the CSR with the offline Root CA

1. Securely transfer the generated `.req` file to the offline Root CA.
2. Submit the request and issue a subordinate CA certificate according to your Root CA procedures.
3. Securely transfer the issued CA certificate and any required CA chain certificates back to the subordinate CA server.
4. Place the issued subordinate CA certificate at:

```text
C:\CertData\TectocloudNDESIssuingCA.cer
```

Verify the certificate belongs to the generated request and chains to the intended Root CA. Ensure the Root CA certificate and revocation information are available to relying parties.

### Phase 2: Install certificate and configure CA

```powershell
.\Deploy-SubCA.ps1 -Phase 2
```

The script:

1. Checks that the expected signed certificate file exists.
2. Installs it using `certutil -installcert`.
3. Configures CA validity, CRL, overlap, and audit registry settings.
4. Configures AIA and CDP publication URLs.
5. Starts or restarts `CertSvc` and waits for it to run.
6. Enumerates `.crt` and `.crl` files in the CA enrollment directory and attempts to copy them to the PKI share.
7. Displays service status and the configured AIA/CDP registry values.

## Important limitations in script version 2.0

Some operations are **commented out** in the supplied script and are not performed automatically:

- **Initial CRL generation:** `certutil -crl` is commented out, although the script still prints an “Initial CRL generated” message. Do not treat that message as confirmation.
- **Publication prechecks:** Checks for share availability and the existence of CA/CRL files are commented out. A successful phase does not by itself prove HTTP accessibility.
- **Active Directory publication:** `certutil -dspublish` examples are commented out. Review the intended CA certificate and CRL publication targets before running them manually.
- **Test enrollment:** The sample `certreq` commands are commented out.
- **NDES gMSA:** The example `New-ADServiceAccount` and `Set-ADServiceAccount` commands are commented out; gMSA creation is not part of automated deployment.

The script's AIA/CDP entries also require design review: the configured URL flags determine whether a location is used for publication, included in issued certificates, or included in CRLs. Confirm the paths and flags match your intended architecture.

## Post-deployment validation

Run these checks from an elevated session:

```powershell
# Verify the CA service
Get-Service CertSvc

# Inspect AIA and CDP configuration
certutil -getreg CA\CACertPublicationURLs
certutil -getreg CA\CRLPublicationURLs

# Inspect CRL configuration
certutil -getreg CA\CRLPeriod
certutil -getreg CA\CRLPeriodUnits
certutil -getreg CA\CRLDeltaPeriod
certutil -getreg CA\CRLDeltaPeriodUnits

# Generate a CRL if required by your publication procedure
certutil -crl

# Review locally available CA certificates and CRLs
Get-ChildItem "$env:windir\System32\CertSrv\CertEnroll" -Include *.crt,*.crl -Recurse
```

Also validate:

- The CA certificate chain and revocation status.
- The intended CRL files exist and are current.
- Files have been published to the intended repository.
- HTTP AIA/CDP URLs are reachable from relying clients.
- AD publication is complete where required.
- An authorized test certificate can be enrolled and validated.
- The CA's audit policy and event logging meet operational requirements.

## Troubleshooting

| Symptom | Suggested check |
| --- | --- |
| AD CS installation requests a restart | Restart the server, then rerun Phase 1. |
| CSR missing after Phase 1 | Review AD CS installation output and the configured request path. |
| Phase 2 cannot find the certificate | Check the expected `.cer` filename and location. |
| `certutil -installcert` fails | Confirm the certificate matches the CA request and that the chain is trusted. |
| `CertSvc` does not start | Review the Certificate Services event logs and CA configuration. |
| Publication copy fails | Verify the UNC share, permissions, network connectivity, and destination path. |
| CRL is missing or stale | Generate a CRL and verify publication and retrieval separately. |

## Security and operational notes

- Protect CA private keys and restrict administrative access to the issuing CA.
- Do not store private keys or sensitive deployment material on the public certificate publication share.
- Use a controlled, audited process to transfer CSR and issued certificates to and from the offline Root CA.
- Keep Root CA signing, CRL publication, and NDES service-account provisioning as separate operational responsibilities.
- Validate changes in a lab before production use.
- Back up the CA certificate, private key, database, and configuration according to your recovery strategy.

## Scope

This script deploys and configures an **Enterprise Subordinate CA** intended for NDES-related certificate issuance. It does **not** install or configure the NDES role, Intune Certificate Connector, SCEP profiles, or certificate templates.
