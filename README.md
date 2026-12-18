# IBC – IB Gateway with TOTP support

This is an independent fork of the original IBC project, which was retired on September 1, 2026. I use IBC in my own trading infrastructure and have made this fork publicly available to keep it working with IB Gateway. There are no plans for active feature development or architectural changes.

The Dockerfile provides a complete, self-contained IB Gateway environment, combining the latest available IB Gateway Stable standalone release at build time with IBC compiled from source and the integrated [Kesor TOTP patch](https://github.com/kesor/ibc-totp). It includes the Java runtime, a virtual display and VNC access. No separate installation of IB Gateway, IBC or Java on the host is required.

## Scope and documentation

This container is specifically intended for IB Gateway, not Trader Workstation (TWS). The original IBC source code and user guide have been retained, including references to TWS and native installations on Windows, macOS and Linux. Those instructions describe the original IBC project and may differ from, or not apply to, this containerized setup.

The container itself uses Linux x86-64 (amd64). It can run on Linux, Windows or macOS hosts that support compatible Linux containers, as well as Kubernetes. Other CPU architectures may require emulation and are not documented or tested here. The host operating system does not need its own IBC or Java installation.

For building and running this fork as a container, follow the Docker and Kubernetes instructions below. The original IBC documentation remains useful for application settings and general IBC behavior.

See also the [security considerations of the Kesor TOTP implementation](https://github.com/kesor/ibc-totp#readme).

## Docker image

The [Dockerfile](Dockerfile) builds the complete headless IB Gateway environment as a Linux x86-64 container image. It uses a multi-stage build:

### Build stage

- Downloads and installs the current IB Gateway Stable standalone release directly from Interactive Brokers.
- Downloads GoogleAuth 1.5.0 and Commons Codec 1.17.1 from Maven Central.
- Compiles IBC from the source code in this repository using Eclipse Temurin JDK 25 and the original Ant build (`ant clean dist`), against the installed Gateway JAR files.
- Verifies that the integrated Kesor TOTP patch is present in the compiled IBC code.

### Runtime stage

- Uses Ubuntu Resolute and upgrades installed OS packages during the image build.
- Copies the installed Gateway, its bundled Java runtime and the compiled IBC distribution into the final image. The Java compiler and Ant are not included.
- Installs Xvfb for headless operation, x11vnc for remote access to the graphical interface, and socat for forwarding API connections.
- Runs as a non-root user (UID/GID 500).
- Uses [run.sh](run.sh) to load the configuration and credentials, start the virtual display, VNC and IBC, and exit if a required process stops.

No pre-built IBC archive, local Java dependencies or IBKR installer are required. Credentials are supplied at runtime, not during the build.

### Building the image

Install Docker with BuildKit support, then run:

```bash
git clone https://github.com/aslomp/IBC.git
cd IBC

docker build --pull --no-cache -t ibgateway:stable .
```

Using `--pull --no-cache` refreshes the base images, downloads the current Stable Gateway installer, and reruns the OS package upgrade. The installer URL points to a moving Stable release rather than a fixed IB Gateway version.

If you only want to refresh the Gateway download and reuse other cached layers, use the supported build argument:

```bash
docker build --pull \
    --build-arg IB_GATEWAY_CACHE_BUST="$(date +%s)" \
    -t ibgateway:stable .
```

This does not guarantee that the OS package upgrade layer is rerun. Use the full no-cache build above when refreshing security updates.

### Distribution policy

Pre-built Docker images containing IB Gateway are intentionally not distributed by this project.

IB Gateway is proprietary software owned by Interactive Brokers and is not covered by the IBC GPL license. The Dockerfile downloads IB Gateway directly from the official IBKR servers during the build process.

Users are responsible for building their own images and complying with the applicable Interactive Brokers licensing terms. Do not publicly redistribute images containing IB Gateway unless you have the necessary permission from Interactive Brokers.

The IBC source code is distributed under its original GPL license; see [LICENSE.txt](LICENSE.txt).

### Pushing to a private container registry

```bash
docker tag ibgateway:stable your-registry/ibgateway:stable
docker push your-registry/ibgateway:stable
```

Replace `your-registry` with your own private registry and repository prefix. Authenticate to the registry first if required. The resulting image can be used in the Kubernetes deployment below.

Test a newly built image with a paper trading account before using it with a live account. Keep the previous working image available using a distinct tag or image digest.

## Kubernetes Deployment

I run the Docker image in my own Kubernetes cluster. The following example shows how to mount the IBC configuration and credentials into the container.

### Pod configuration

Add the following to the Pod spec (under `spec.template.spec` for a Deployment):

```yaml
securityContext:
  fsGroup: 500

volumes:
  - name: ibc-config
    configMap:
      name: ibc-config

  - name: ibc-secrets
    secret:
      secretName: ibc-bv
      defaultMode: 288 # 0440
      items:
        - key: config.ini
          path: tws.secrets

containers:
  - name: ibgateway
    image: your-registry/ibgateway:stable

    volumeMounts:
      - name: ibc-config
        mountPath: /tmp/config
        readOnly: true

      - name: ibc-secrets
        mountPath: /docker
        readOnly: true

    env:
      - name: IBC_SRC
        value: /tmp/config/config.ini

      - name: SECRET_FILE
        value: /docker/tws.secrets

    ports:
      - name: api
        containerPort: 4002

      - name: vnc
        containerPort: 5900
```

Replace the example image reference with your own built image.

### IBC configuration

Create a ConfigMap named `ibc-config` with a key named `config.ini` containing your regular IBC configuration. Use [resources/config.ini](resources/config.ini) as a starting point. Configure the trading mode (use paper trading for initial tests) and the other IBC settings as required. The container forwards port 4002 to the Gateway API on port 4001 inside the container, so configure the Gateway API to listen on port 4001.

### Credentials and TOTP

Create a Kubernetes Secret named `ibc-bv` containing a key named `config.ini` with the following content:

```bash
IbLoginId='YOUR_IBKR_USERNAME'
IbPassword='YOUR_IBKR_PASSWORD'
TWS_TOTP_SECRET='YOUR_TOTP_SECRET'
```

The Secret key is mounted as `/docker/tws.secrets`. The startup script copies the regular IBC configuration to a writable file and merges these credentials into it, mapping `TWS_TOTP_SECRET` to the IBC setting `TwsTotpSecret`.

The credentials file is sourced by Bash, so values must be correctly shell-quoted. Only use a trusted credentials file.

**Security:** Never commit real credentials or TOTP secrets to version control. Storing both the password and the TOTP seed on the same system reduces the independence of the second factor. Restrict access to Kubernetes Secrets, the container, VNC, and logs. The TOTP patch and startup script may log sensitive authentication information, including the TOTP seed, generated codes and VNC password. Do not share unredacted logs. See the [security warning in the Kesor project](https://github.com/kesor/ibc-totp#readme).

### Exposed ports

| Port | Description |
| --- | --- |
| 4002 | IB Gateway API (forwarded to port 4001 internally) |
| 5900 | VNC access |

### Network and account security

For Kubernetes deployments, use a network plugin that enforces [NetworkPolicies](https://kubernetes.io/docs/concepts/services-networking/network-policies/) and apply a restrictive NetworkPolicy to the IB Gateway pods.

- Deny ingress by default and allow TCP port 4002 only from authorized trading applications.
- Restrict VNC (TCP port 5900) to trusted administrative access, preferably through an authenticated Kubernetes port-forward. Do not expose the API or VNC directly to the public internet.
- Restrict outbound traffic to the DNS and IBKR services required by Gateway, using firewall or CNI capabilities appropriate to your environment. Verify that login and reconnection continue to work.
- Restrict Kubernetes RBAC access to Secrets, pod execution, port-forwarding and logs. NetworkPolicies are an additional layer of protection, not a substitute for these controls.

Apply restrictions on the Interactive Brokers side as well:

- Where supported by your account type, create a dedicated automation user with only the trading, market data and other permissions actually required by your application. Do not grant funding, withdrawal or unnecessary account administration permissions.
- Use [IBKR IP restrictions](https://www.ibkrguides.com/clientportal/usersettings/iprestrictions.htm), where available, to restrict trading access to the trusted public outbound IP address(es) of your infrastructure. This is the IP address seen by IBKR, not the internal Kubernetes pod or Service address.
- Keep administrative access and its authentication factors separate from the automation environment. For read-only integrations, enable the Gateway's read-only API setting.

See [IBKR Users and Access Rights](https://www.ibkrguides.com/clientportal/uar/users.htm) for account-side configuration. Available permissions and restrictions depend on the account type. IBKR IP restrictions protect trading access but do not necessarily block all administrative access.

These controls are especially important when the IBKR password and TOTP seed are stored in the same environment. They reduce the impact of a compromised container or credential but do not eliminate the associated risk.

## ORIGINAL PROJECT RETIREMENT

>**This project has been retired, as of 1 September 2026. By 'retired', I mean that
there will be no further development of IBC, other than completing work in progress
at that date and fixing any significant newly reported bugs.**
>
>**Nor will IBC be actively supported on this repository.**

>See [Discussion 347](https://github.com/IbcAlpha/IBC/discussions/347) for the
>reasons for this. If you have any queries regarding this, or you need to report new
>bugs, please post them on the [IBC User Group](https://groups.io/g/ibcalpha). Please
>do not submit requests for further enhancements to the User Group.

>This project repository has been archived. All the repository data is preserved intact,
>but it is read-only: so no new issues, pull requests, discussions or comments can be
>added.

>However you can still download releases, and fork the project should you wish to
>carry it forward yourself.

>It is intended to produce a final release that clears all outstanding issues.
>This may take some time, and may involve interim releases. 

>Thanks to all who have engaged with IBC (and its predecessor IBController) over the past
> 23 years

<br><br>

## Original IBC functionality

The following describes the capabilities of the upstream IBC project. TWS-specific functionality and native installation details do not apply to the Docker image provided by this fork.

[Original IBC releases](https://github.com/IbcAlpha/IBC/releases/latest) | [Releases of this fork](https://github.com/aslomp/IBC/releases)

IBC automates many aspects of running [Interactive Brokers](https://www.interactivebrokers.com) [Trader Workstation and Gateway](https://www.interactivebrokers.com/en/index.php?f=14099#tws-software)
that would otherwise involve manual intervention. It's especially useful for
those who run automated trading systems based on the [Interactive Brokers API](http://interactivebrokers.github.io),
but many manual traders find it helpful as well.

Here are some of the things it will do for you:

* It automatically fills in your username and password in the Login
dialog when TWS or Gateway start running, and clicks the Login button
* It can ensure that while a TWS/Gateway session is running, attempts to
logon from another computer or device do not succeed
* It can participate in Two Factor Authentication using IBKR Mobile in such
a way that users who miss the 2FA alert on their device will automatically
have further opportunities without needing to be at the computer
* It handles various dialog boxes which TWS sometimes displays, to keep
things running smoothly with no user involvement
* It allows TWS and Gateway to be auto-restarted each day during the week,
without the user having to re-authenticate
* It allows TWS and Gateway to be shut down at a specified time every day
* It allows TWS to be shut down at a specified time on a specified day
of the week
* It can be remotely instructed to shut down TWS or Gateway, which can
be useful if they are running in the cloud or on an inaccessible computer

The original IBC project supports native installations on Windows, macOS and Linux. This fork's Docker deployment uses the Linux container runtime described above.

### Authentication and original IBC documentation

The original IBC supports username and password entry and interaction with IBKR Mobile authentication. This fork also integrates the Kesor TOTP implementation for compatible authenticator prompts. Other authentication methods may still require manual interaction. The original IBC user guide describes the upstream authentication behavior and may not cover the integrated TOTP feature.

Users migrating from IBController can refer to the [IBC User Guide](userguide.md) for historical migration information. Newly built images should be tested before deployment.

Downloads
---------

For the containerized IB Gateway setup, clone this repository and build the Docker image using the instructions above. The original IBC project also provides [native release ZIP files](https://github.com/IbcAlpha/IBC/releases/latest) for Windows, macOS and Linux; these are upstream releases and are not required for this Docker deployment.

User Guide
----------

The original [IBC User Guide](userguide.md) is retained as a reference for IBC settings and behavior. Its native installation instructions, TWS-specific sections and platform-specific startup procedures may differ from this Docker deployment. Use the Docker and Kubernetes instructions in this README for container setup.

Support
-------

The upstream documentation discusses the offline and self-updating versions of TWS. This distinction is not relevant to the Docker build, which downloads the IB Gateway Stable standalone installer directly from IBKR.


If you need assistance with running IBC, or have any queries or suggestions
for improvement, you should join the [IBC User Group](https://groups.io/g/ibcalpha).

If you're convinced you've found a bug in IBC, please report it via either
the
[IBC User Group](https://groups.io/g/ibcalpha) or the
[GitHub Issue Tracker](https://github.com/IbcAlpha/IBC/issues).
Please provide as much evidence as you can, especially the versions of IBC
and TWS/Gateway you're using and a full description of the incorrect
behaviour you're seeing.

Note that IBC creates a log file that records a lot of useful information
that can be very helpful in diagnosing users' problems. The location of
this log file is prominently displayed in the window that appears when you
run IBC. Please attach only relevant, redacted excerpts to problem reports. Never include credentials, TOTP seeds or codes, VNC passwords, or other sensitive account information.

Contributing
------------

There are several ways you may be able to contribute to IBC's ongoing
development and support. Please read the
[contributor guidelines](CONTRIBUTING.md), and send us a
[pull request](../../pulls).

We also thank past contributors to the IBController project from which
IBC was forked: Richard King, Steven Kearns, Ken Geis, Ben Alex and
Shane Castle.

License
-------

IBC is licensed under the
[GNU General Public License](http://www.gnu.org/licenses/gpl.html) version 3.

History
-------

A brief note by Richard L King (rlktradewright on GitHub) updated
5 April 2019.

IBC is a fork of the original
[IBController project](https://github.com/ib-controller/ib-controller).
For many years, from 2004 to early 2018, I was the primary
maintainer, developer and supporter for that project.

For reasons beyond my control, in early 2018 I decided to withdraw my direct
support for the original project, and to create this fork. It is my intention
to ensure that this fork continues to be developed and supported to the high
standards of the past.

The status of the original IBController repository now seems unclear, so
IBController users are invited to switch to IBC.

If you switch from IBController to IBC, please note that there are some
significant differences, and it's best to install IBC from scratch using
the download on the [Releases page](https://github.com/IbcAlpha/IBC/releases).
The last section of the [IBC User Guide](userguide.md) contains useful
information about these differences.



