## CONTINUATION ##

This is a fork of the original repository. Since I need and use it, I forked it and will contains the Kesor TOTP patch. I will not work on future work since everything I need is there.
Nor will I do active development except for keeping it running.
See the [Kesor patch](https://github.com/kesor/ibc-totp), especially its security warning.


  
## Docker image

The [Dockerfile](Dockerfile) builds a self-contained, headless IB Gateway image for Linux x86-64. It uses a multi-stage build:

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

**Download the
[latest official release here](https://github.com/aslomp/IBC/releases/latest)**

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

IBC runs on Windows, macOS and Linux.

> IMPORTANT NOTICES
>
> Please note that IBC cannot automatically complete your login if
Interactive Brokers have given you a card or device that you must use
during login. IBC can still enter your username and password, but you
will have to type in the relevant code, or use the IBKR Mobile app to
complete the login. You can request Interactive Brokers (via your
Account Management page on their website) to relax this requirement
when logging in to TWS or Gateway, but you will lose certain guarantees
should you suffer losses as a result of your account being compromised.
>
> If you're moving to IBC from IBController, there are some changes
that you'll have to make. See the [IBC User Guide](userguide.md) for
further information.
>
> No guarantee is given that this repository will be in a fully
self-consistent state at all times. In particular, if you build IBC.jar
directly from this repository, you should test thoroughly before
deploying it (an example of this might be when composing a Docker image).


Downloads
---------

If you just want to use IBC without modifying it, you should download
the latest official release ZIP which you can find
[here](https://github.com/IbcAlpha/IBC/releases/latest). Note that
there are separate release files for Windows, macOS and Linux.

Users who want to make changes to IBC should clone this repository
in the usual way.

User Guide
----------

Please see the [IBC User Guide](userguide.md) for installation and
usage instructions. The User Guide is also included as a PDF file in the
download ZIPs.

Support
-------

> IMPORTANT
> By far the most common problem that users have when setting up IBC
is the result of trying to use it with the self-updating version of TWS.
>
>**IBC DOES NOT WORK with the self-updating version of TWS.**
>
>You must install the offline version of TWS for use with IBC.
>
>Note however that there is no self-updating version of the Gateway, so the
normal Gateway installer will work fine if you only want to use the Gateway.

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



