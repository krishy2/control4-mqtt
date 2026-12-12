<!-- Copyright 2026 Control Pro. All rights reserved. -->

<img alt="MQTT" src="./images/header.png" width="500"/>

______________________________________________________________________

# <span style="color:#660066">Overview</span>

> DISCLAIMER: This software is neither affiliated with nor endorsed by either
> Control4 or MQTT.

The MQTT Broker driver gives the MQTT drivers below their MQTT connection. It
works in one of two modes:

- **External**: connects to an MQTT broker on the network (Mosquitto, Home
  Assistant, ...).
- **Built-in**: the controller is the broker. MQTT devices such as Tasmota
  connect straight to the controller, with no extra hardware or software.

The other MQTT drivers work the same in both modes, and connect themselves to
this driver: there is nothing to bind in the Connections tab, whichever driver
is added first.

## Driver Suite

The MQTT driver suite consists of eight drivers:

| Driver                     | Direction     | Purpose                                                                                                 |
| -------------------------- | ------------- | ------------------------------------------------------------------------------------------------------- |
| **MQTT Broker**            | N/A           | The MQTT connection: an external broker, or the built-in one                                            |
| **MQTT General**           | Inbound       | External MQTT device -> Control4 (create relays, contacts, buttons, variables from MQTT topics)         |
| **MQTT Light**             | Bidirectional | One MQTT light as a native Control4 light (on/off, dimmer, color temperature, color)                    |
| **MQTT Shutter**           | Bidirectional | One MQTT shutter or blind as a native Control4 blind (position, open/close/stop, slats)                 |
| **MQTT Fan**               | Bidirectional | One MQTT fan as a native Control4 fan (on/off, speeds, preset, reverse)                                 |
| **MQTT Thermostat**        | Bidirectional | One MQTT thermostat as a native Control4 thermostat (temperature, setpoints, modes, fan, humidity)      |
| **MQTT General w Webview** | Inbound       | MQTT values (air-quality sensors, ...) as a WebView button in Comfort, on touch screens and in the apps |
| **MQTT Irrigation**        | Outbound      | A Tasmota relay board as an irrigation controller (zones, programs, weather adjustment)                 |

**Typical Setup:**

1. Add the **MQTT Broker** driver and choose its mode
1. Add one **MQTT Light** per MQTT light (Tasmota, Zigbee2MQTT, ESPHome, ...)
1. Add one **MQTT Shutter** per shutter or blind (Tasmota, Shelly, ESPSomfy-RTS,
   Zigbee2MQTT, ...)
1. Add one **MQTT Fan** per fan (Tasmota iFan, Zigbee2MQTT, Shelly relay, ...)
1. Add one **MQTT Thermostat** per thermostat (Tasmota, TuyaMCU, ...)
1. Add **MQTT General** for other MQTT devices: relays, contacts, buttons,
   sensors
1. Add **MQTT General w Webview** to show an MQTT device's values as a WebView
   button in Comfort, on touch screens and in the mobile apps
1. Add one **MQTT Irrigation** per Tasmota relay board that switches irrigation
   valves

# <span style="color:#660066">Index</span>

<div style="font-size: small">

- [System Requirements](#system-requirements)
- [Features](#features)
- [Installer Setup](#installer-setup)
  - [Driver Installation](#driver-installation)
  - [Built-in Broker Setup](#built-in-broker-setup)
  - [External Broker Setup](#external-broker-setup)
  - [Shelly Setup](#shelly-setup)
  - [Zigbee Gateway Setup](#zigbee-gateway-setup)
  - [ESPSomfy-RTS Setup](#espsomfy-rts-setup)
  - [Driver Properties](#driver-properties)
  - [Driver Actions](#driver-actions)
  - [Programming](#programming)
- [Support](#support)
- [Changelog](#changelog)

</div>

# <span style="color:#660066">System Requirements</span>

- Control4 OS 3.3+ (the built-in broker has been tested on OS 4.x)
- External mode: an MQTT broker reachable on the local network

# <span style="color:#660066">Features</span>

- Local network communication requiring no cloud services
- **Built-in broker** for up to a few hundred devices on a trusted home network:
  MQTT 3.1 and 3.1.1, retained messages, Last Will, wildcards
- **External broker** with username/password authentication and automatic
  reconnection
- **Tasmota discovery**: finds Tasmota devices so the MQTT Light, Shutter and
  Fan drivers can set themselves up from a list
- **Shelly discovery**: finds Shelly Gen2+ devices (Plus, Pro, Gen3, Gen4) and
  their dimmer, CCT, RGB, RGBW and relay outputs, for the same list
- **Zigbee discovery**: finds the lights paired to Tasmota Zigbee gateways, for
  the MQTT Light's list
- **ESPSomfy-RTS discovery**: finds the Somfy RTS shades and groups of
  ESPSomfy-RTS controllers, for the MQTT Shutter's list
- Manages subscriptions for connected child drivers
- Message caching for late-subscribing devices
- Automatic updates of all MQTT drivers from GitHub

# <span style="color:#660066">Installer Setup</span>

## Driver Installation

1. Download the latest release from
   [GitHub](https://github.com/krishy2/control4-mqtt/releases/latest).

1. [Install](<(https://www.control4.com/help/c4/software/cpro/dealer-composer-help/content/composerpro_userguide/adding_drivers_manually.htm)>)
   the `cp_mqtt_broker.c4z`, `cp_mqtt_general.c4z`, `cp_mqtt_light.c4z`,
   `cp_mqtt_shutter.c4z`, `cp_mqtt_fan.c4z`, `cp_mqtt_thermostat.c4z`,
   `cp_mqtt_general_webview.c4z` and `cp_mqtt_irrigation.c4z` drivers.

1. In Composer's "Search" tab, search for "MQTT Broker" and add the driver to
   your project.

   > ⚠️ Use a **_single_** broker driver per broker. Only one driver can run the
   > built-in broker on a given port.

1. Choose the [Broker Mode](#broker-mode--external--built-in-) and follow the
   matching setup below.

## Built-in Broker Setup

1. Set **Broker Mode** to `Built-in`.

1. [`Driver Status`](#driver-status-read-only) shows
   `Built-in broker on port 3883: 0 devices`.

1. Give the controller a fixed IP address (a DHCP reservation), because every
   device is configured with it.

1. On each Tasmota, open Configuration → Configure MQTT, set **Host** to the
   controller's IP address and **Port** to `3883`, and save. User and password
   are not checked and can stay as they are.

1. **Connected Devices** counts up as devices connect. Run
   [Print Clients](#print-clients) to see them.

Port 1883 is used by the controller's own system broker, so the built-in broker
uses 3883 by default.

The built-in broker is meant for a trusted home network: it does not check user
names or passwords and does not encrypt. Use External mode with a broker of your
own if you need those.

## Shelly Setup

Shelly Gen2+ devices (Plus, Pro, Gen3, Gen4) are found in both modes. In the
Shelly's web page open **Settings → MQTT** and set:

| Setting                            | Value                                                                    |
| ---------------------------------- | ------------------------------------------------------------------------ |
| Enable                             | On                                                                       |
| Server                             | Built-in: `<controller IP>:3883`; External: your broker's `host:port`    |
| Client ID                          | Leave as it is (the device ID)                                           |
| MQTT Prefix                        | Leave as it is (the device ID), or a custom prefix of one or two levels  |
| User / Password                    | Empty in Built-in mode; your broker's account in External mode           |
| SSL/TLS                            | No TLS                                                                   |
| RPC over MQTT                      | On (the default): the light controls the device with it                  |
| RPC status notifications over MQTT | On (the default): the light follows the device with them                 |
| Generic status update over MQTT    | Optional, not needed                                                     |
| Enable MQTT control                | On (the default): the broker asks devices to announce themselves with it |

Save; the Shelly reconnects. Within a few seconds of connecting it appears in
[Shelly Devices](#shelly-devices-read-only) and in the MQTT Light's Discovered
Device list. Names come from the Shelly: its **Device name** and each output's
name (**Channel name** or **Light name**), so name them on the Shelly first.

How it works: when a Shelly publishes `<prefix>/online`, the driver sends
`announce` to `<prefix>/command`; the Shelly answers on `<prefix>/announce`, and
the driver reads its outputs with `Shelly.GetConfig` over RPC (answers on
`control4/shelly/rpc`). The driver also asks all devices on `shellies/command`
when it connects and every 15 minutes. In External mode a custom prefix with
more than two levels is found only through that broadcast. Gen1 devices (Shelly
1, 2.5, Dimmer 2, RGBW2, Bulb, Duo) are not supported.

## Zigbee Gateway Setup

Lights paired to a Tasmota Zigbee gateway are found in both modes and appear in
the MQTT Light's Discovered Device list as, for example,
`spot1 [zigbee] White light`. Nothing has to be set up beyond Tasmota discovery
(`SetOption19 0`, the default).

How it works: the driver sends `ZbStatus1` to every Tasmota it finds; a Zigbee
gateway answers with its paired devices, and each is then read with
`ZbStatus3 <device>`. A device is a light when it has the On/Off cluster (`O01`
in its `Config`). Its type is the light type set with `ZbLight`, which Tasmota
shows on the Level entry (`L01.2` is type 2); without one, a light that reports
color temperature mode is a white light, one with the Level cluster (`L01`) a
dimmer and one without a switch. A `ZbLight` run on the gateway is picked up at
once. The list is read again when the gateway connects, every 15 minutes, and
when a device the driver does not know reports.

Recommended on the gateway:

- Name every device: `ZbName 0x372D,Kitchen_spot`. The name is used for the
  light in Control4. Unnamed devices are listed by model and address.
- Set the right light type: `ZbLight <device>,<type>` with 0 on/off, 1 dimmer, 2
  white with color temperature, 3 RGB, 4 RGBW, 5 RGB with color temperature.
  Many bulbs have no type until this is run and are then offered as dimmers
  only; their Device Notes say which `ZbLight` to run.
- `SetOption89 1` (a topic per device: `tele/zigbee/E53A/SENSOR`). Without it
  every device reports on `tele/zigbee/SENSOR`; both work, and so do
  `SetOption83` and `SetOption112`, which the driver learns from the messages.

Commands go to `cmnd/<gateway>/ZbSend` and name the device by its IEEE address,
so they keep working after a rename or a new short address. Brightness and color
temperature are sent as the standard Zigbee commands with Control4's fade time
(`0008!04` Move to Level with On/Off, `0300!0A` Move to Color Temperature), so
the bulbs fade, turn on and turn off smoothly themselves. In the MQTT Light,
Zigbee Light Type can set what a light is when the gateway has no type for it.
Color is not controlled through the gateway yet: on/off, brightness and color
temperature are. Checks for a light that does not behave (light type, link
quality, fades) are in the MQTT Light documentation, under Zigbee
Troubleshooting. Sensors, the IKEA STARKVIND and other non-light devices are not
listed yet.

## ESPSomfy-RTS Setup

[ESPSomfy-RTS](https://github.com/rstrouse/ESPSomfy-RTS) controls Somfy RTS
motors by radio from an ESP32. Its shades and groups are found in both modes and
appear in the MQTT Shutter's Discovered Device list as, for example,
`ESPSomfyRTS [somfy] Living Room`. In the controller's web page open **Settings
→ Network → MQTT** and set:

| Setting            | Value                                                                  |
| ------------------ | ---------------------------------------------------------------------- |
| Enable MQTT client | On                                                                     |
| Protocol           | `MQTT` (not MQTTS)                                                     |
| Host / Port        | Built-in: the controller's IP and `3883`; External: your broker        |
| Username/Password  | Empty in Built-in mode; your broker's account in External mode         |
| Root Topic         | Any of zero, one or two levels, for example `somfy` (empty also works) |
| Publish Discovery  | Optional: Home Assistant discovery, not needed for Control4            |

Save. The controller publishes every shade and group when it connects, retained,
and they appear in [ESPSomfy Shades](#espsomfy-shades-read-only) a few seconds
later. Names come from ESPSomfy: name the shades and groups there first. Set
each shade's type (roller, blind, awning, shutter, drapery, ...) and tilt type
in ESPSomfy too: the MQTT Shutter works out from them which way opens and
whether it has slats.

How it works: the driver reads `<root>/shades`, `<root>/groups` and each shade's
`name`, `shadeType`, `tiltType` and `flipPosition` (and the controller's `host`
and `ipAddress`). Dry contact shades are switches in ESPSomfy and are not
listed. In External mode the driver subscribes to these topics for Root Topics
of up to two levels.

## External Broker Setup

1. Set **Broker Mode** to `External`.

1. Fill in the [External Broker Settings](#external-broker-settings) with the
   connection information.

1. After a few moments the [`Driver Status`](#driver-status-read-only) will
   display `Connected`. If the driver fails to connect, set the
   [`Log Mode`](#log-mode--off--print--log--print-and-log-) property to `Print`
   and run action [`Reconnect`](#reconnect). Then check the Lua output window
   for more information.

## Driver Properties

### Update Settings

#### Automatic Updates

Turns automatic updates of all MQTT drivers from GitHub on or off.

#### Update Channel

Sets the update channel for which releases are considered during an automatic
update from the GitHub repo releases.

### Driver Settings

#### Driver Status (read-only)

Displays the current status of the driver.

#### Driver Version (read-only)

Displays the current version of the driver.

#### Log Level \[ Fatal | Error | Warning | **_Info_** | Debug | Trace | Ultra \]

Sets the logging level. Default is `Info`.

#### Log Mode \[ **_Off_** | Print | Log | Print and Log \]

Sets the logging mode. Default is `Off`.

#### Broker Mode \[ **_External_** | Built-in \]

`External` connects to an MQTT broker on the network. `Built-in` makes the
controller the broker. Changing it restarts the MQTT connection; the other
drivers reconnect on their own.

#### Shelly Devices (read-only)

How many Shelly Gen2+ devices the broker has found. See
[Shelly Setup](#shelly-setup). The list is kept when the controller restarts.

#### Zigbee Devices (read-only)

How many devices are paired to the Tasmota Zigbee gateways the broker has found.
See [Zigbee Gateway Setup](#zigbee-gateway-setup). The list is kept when the
controller restarts.

#### ESPSomfy Shades (read-only)

How many shades (and groups) the broker has found on ESPSomfy-RTS controllers.
See [ESPSomfy-RTS Setup](#espsomfy-rts-setup). The list is kept when the
controller restarts.

#### Tasmota Devices (read-only)

How many Tasmota devices the broker has found. Tasmota announces itself on
`tasmota/discovery/<MAC>/config` when it connects, as long as discovery is on
(`SetOption19 0`, the default). This works in both modes. The list is kept when
the controller restarts, and the MQTT Light driver offers these devices in its
Tasmota Device list.

### External Broker Settings

Shown in External mode.

#### Broker Address

Sets the broker IP address (e.g. `192.168.1.30`). Domain names are allowed as
long as they can be resolved to an accessible IP address by the controller.
HTTPS is not supported.

> ⚠️ If you are using an IP address, you should ensure it will not change by
> assigning a static IP or creating a DHCP reservation.

#### Port

Sets the broker port. The default port for most brokers is `1883`.

#### Username

Sets the username for broker authentication (optional).

#### Password

Sets the password for broker authentication (optional).

#### Keep Alive

Sets the keep-alive interval in seconds. Default is `60`.

### Built-in Broker

Shown in Built-in mode.

#### Listen Port

The port devices connect to. Default `3883`.

#### Max Clients

New connections above this many are refused. Default `250`.

#### Connected Devices (read-only)

MQTT devices connected to the built-in broker.

#### Messages per Second (read-only)

Messages received per second, over the last 5 seconds.

#### Broker Errors (read-only)

Protocol, socket and driver errors since the broker started, with the most
recent one. Should stay `0`.

#### Timer Lag (read-only)

How late a 1-second timer fires: a measure of how busy the controller is. A few
milliseconds is normal.

## Driver Actions

### Reconnect

External mode: reconnects to the MQTT broker. Built-in mode: restarts the
built-in broker; devices reconnect on their own within a few seconds.

### Print Clients

Built-in mode: prints one line per connected device (client id, address,
keepalive, time online, subscriptions, message counts) to the Lua output.

### Print Retained

Built-in mode: prints all retained messages.

### Print Report

Built-in mode: prints every statistic of the built-in broker.

### Reset Statistics

Built-in mode: resets the counters.

### Print Tasmota Devices

Prints every Tasmota device found: name, topic, IP address, model and its lights
and relays with their `POWER` index, plus any settings to change on the device.

### Forget Tasmota Devices

Clears the list. Devices that are connected are found again the next time they
connect (or restart them, or run `SetOption19 0` on them).

### Print Shelly Devices

Prints every Shelly found: name, topic prefix, model and its outputs with their
component (`light:0`, `rgbw:0`, `switch:1`, ...).

### Find Shelly Devices

Asks every Shelly on the broker to announce itself and reads each configuration
again, for example after renaming outputs on a Shelly. Run
[Print Shelly Devices](#print-shelly-devices) a few seconds later.

### Forget Shelly Devices

Clears the Shelly list. Connected devices are found again when they next connect
or with [Find Shelly Devices](#find-shelly-devices).

### Print Zigbee Devices

Prints every Zigbee device found: name, short address, gateway, model, what it
is (light type or `not a light`) and the topic it reports on.

### Find Zigbee Devices

Asks every Tasmota for its Zigbee devices and reads each one again, for example
after pairing, renaming (`ZbName`) or `ZbLight`. Run
[Print Zigbee Devices](#print-zigbee-devices) a few seconds later.

### Forget Zigbee Devices

Clears the Zigbee list. Run [Find Zigbee Devices](#find-zigbee-devices) to read
it again.

### Print ESPSomfy Shades

Prints every ESPSomfy-RTS controller found, with its Root Topic and address, and
each shade and group: its id, name and type (`Roller Shade, tilt, flipped`).

### Forget ESPSomfy Shades

Clears the ESPSomfy list. A controller publishes its shades again when it
reconnects to the broker (restart it, or run [Reconnect](#reconnect) in External
mode).

### Update Drivers

Updates all MQTT drivers to the latest release on GitHub, regardless of the
current version. The log shows each step:

- `Update started: ...` with the installed version of each driver;
- `Update: vYYYYMMDDNN downloaded and sent to the controller`, after which the
  drivers restart;
- after the restart, `Update to vYYYYMMDDNN succeeded` with the new version, or
  `Update to vYYYYMMDDNN FAILED` naming each driver still on another version;
- `Update FAILED: ...` if GitHub could not be reached or a download failed.

Automatic updates report the result the same way after the restart.

## Programming

**Events:**

- **Broker Connected** - Fires when the driver connects to the external broker,
  or the built-in broker starts
- **Broker Disconnected** - Fires when the connection to the external broker is
  lost, or the built-in broker stops

**Conditionals:**

- **Broker Connected** - Check if the broker is connected or disconnected

# <span style="color:#660066">Support</span>

If you have any questions or issues integrating this driver with Control4, you
can file an issue on GitHub:

https://github.com/krishy2/control4-mqtt/issues/new

# <span style="color:#660066">Changelog</span>

<!--
Template for a new release entry (copy below the heading, fill in, uncomment):

## v[Version] - YYYY-MM-DD

### Added
- Added

### Fixed
- Fixed

### Changed
- Changed

### Removed
- Removed
-->

## v2026121200 - 2026-12-12

### Added

- MQTT Irrigation: a new driver that turns a Tasmota relay board (Sonoff 4CH and
  the like) into an irrigation controller for 24VAC valves. Zones started and
  stopped by the driver, four programs with start times, days and a zone
  sequence (cycle and soak), rain delay, and run times adjusted to the
  Open-Meteo forecast (FAO-56 ET0, rain and freeze skips). Tasmota PulseTime is
  kept at Max Run Minutes as a last-resort cap and PowerOnState 0, so a valve
  closes by itself if Control4 goes silent. Programming commands, events and
  variables for zones and programs.

## v2026112600 - 2026-11-26

### Added

- MQTT Shutter: Somfy RTS shades through
  [ESPSomfy-RTS](https://github.com/rstrouse/ESPSomfy-RTS). The MQTT Broker
  finds each controller's shades and groups (ESPSomfy Shades property, Print and
  Forget ESPSomfy Shades actions), in both broker modes, and the MQTT Shutter
  lists them in Discovered Device. Picking one fills in every setting from the
  shade's type, tilt type and Flip Position: positions through the target topic,
  fully open and closed with Up and Down, Stop as the Somfy My button, slats for
  tilting shades, and the controller's online status. Groups open and close.
- MQTT Shutter: three settings for devices like ESPSomfy-RTS, useful by hand
  too: **Target State Topic** (a target on its own topic), **Invert Movement**
  (`-1` opening) and **Stop Only While Moving** (a Somfy My sends an idle shade
  to its favorite position, so Stop goes out only while it moves).

### Fixed

- MQTT Shutter: a message with only the target (on its own topic) no longer ends
  a move Control4 started.

## v2026112109 - 2026-11-21

### Fixed

- MQTT Light: a color sent while a Zigbee light faded off (for example by the
  Daylight Agent) cancelled the Off, leaving the light on at its lowest level. A
  light on its way off now keeps the color for its next On, and only a
  brightness or power command replaces the waiting Off.
- MQTT Light: a scene step that kept the level and changed the color made the
  color jump on lights that fade themselves; the color now takes the step's fade
  time. Control4 is no longer told a level is changing when it stays.
- MQTT Light: turning a light off right after turning it on no longer sends the
  color that was waiting to follow the On.
- MQTT Light: each broker connect re-applied the discovered device and rebuilt
  the light from the last message, often a Zigbee light's color alone, leaving
  its level unknown for a moment and stopping a running scene. Unchanged
  settings are now left alone; changed ones re-read the device's messages
  without forgetting what Control4 was told.

## v2026112108 - 2026-11-21

### Fixed

- MQTT Light: an Advanced Lighting Scene with Zigbee spots stayed Inactive
  although every spot reached its level. A TS0502B sometimes takes a new level
  without reporting it (spot1 went to 2% and reported only its color), so
  Control4 kept the old level. When a level is not confirmed within the fade
  time plus 2 seconds, the light now asks the device once (State Request) and
  tells Control4 the answer. Zigbee lights' State Request now reads On/Off,
  level and color temperature in one go (`cmnd/zigbee/Backlog`, one `ZbSend`
  read per cluster); lights set up from a discovered Zigbee device pick it up by
  themselves after the update.

## v2026112107 - 2026-11-21

### Fixed

- MQTT Light: Zigbee spots (Tuya TS0502B) flashed and went off again when a
  scene turned them on from off. The cause was how they had been turned off:
  with level 0 (Move to Level with On/Off). Turned off that way, the bulb
  flashed and went off the next time it was turned on, whatever came after;
  waiting longer before the color temperature did not help. Off now goes out as
  Power off; a fade off first fades down to the lowest level, then Power off
  when the fade ends. Turning on still fades with the level command, and the
  color temperature goes out 250 ms after it again (the 2-second wait after
  turning on from off is gone). Lights set up from a discovered Zigbee device
  pick up the new Power Command Topic and Payload by themselves when they
  connect to the broker after the update.

## v2026112106 - 2026-11-21

### Fixed

- MQTT Broker: Update Drivers updated the other drivers but not the broker
  itself ("Update to v2026112105 FAILED: cp_mqtt_broker.c4z is on 2026112104").
  The broker closed its connection to the controller once its update requests
  were written, while the controller was still carrying them out one by one; the
  last, the broker's own, was dropped. The connection now stays open (up to 3
  minutes; the broker's own update restarts it). The broker installed before
  this version still has the old behaviour, so install this broker once by hand
  (Composer: Driver, Add or Update Driver or Agent).

## v2026112105 - 2026-11-21

### Fixed

- MQTT Light: Zigbee spots (TS0502B) turned on from off by a scene with a color
  still flashed and went off. Tested on spot2 with a real color change: color
  temperature 1 s after turning on (0.8 s fade) flashed and went off, 2 s after
  was smooth; switching on without a fade flashed too. Turning on from off, the
  color temperature now waits at least 2 s (on a longer fade, until 1.25 s after
  it ends). The earlier test that set one second changed no color.

## v2026112104 - 2026-11-21

### Changed

- MQTT Light: a 0-254 brightness scale (Zigbee) is split for fine control at the
  bottom: device values 0-15 are 0-15% one to one, and 16-254 are spread over
  16-100% (50% is 112, was 127). Levels below 100% are darker than before, most
  at the bottom (15% is 15, was 38), so scene levels may need adjusting.

## v2026112103 - 2026-11-21

### Fixed

- MQTT Light: a Zigbee light (TS0502B) turned on from off by a scene with a
  color sometimes flashed and stayed off. Console tests on spot2 from off:
  brightness with color temperature 250 ms in, or color temperature first, both
  flashed and switched off; color temperature one second after the 0.8 s fade
  stayed on. Turning on from off, the color temperature now follows once the
  fade on has finished (fade time plus 250 ms); a light already on keeps the 250
  ms order.

## v2026112102 - 2026-11-21

### Fixed

- MQTT Light: a color temperature sent by Control4 (as xy) reached the bulb up
  to about 20 K too warm: the xy-to-Kelvin conversion was McCamy's
  approximation, so the "Relax" preset's 2240 K went out as 2224 K (450 instead
  of 446 mireds) and the bulb reported 2220 K. The conversion is now exact for
  colors on the white line (a Kelvin to xy and back is the same Kelvin), and
  reads colors off it as before.
- MQTT Light: a command or scene step setting 0% with a color now tells Control4
  that color at once, ahead of the off (the bulb stays off and gets it at the
  next On), and the bulb's old color reported while it is off does not undo it.
  Scenes with lights at 0% and a color can show active.

## v2026112101 - 2026-11-21

### Fixed

- MQTT Light: Advanced Lighting Scenes with a color never showed active. The
  light reported the color it landed on, slightly off the scene's (a TS0502B
  asked for the "Relax" preset's 2240 K reports 2220 K), and the scene agent
  compares exactly. While the light is within 10 mireds (or 0.01 in xy for full
  color) of the color it was asked for, Control4 is now told that color; a color
  set by something else is told as reported.

## v2026112100 - 2026-11-21

### Changed

- MQTT Light: the debug log shows every report the light sends Control4
  (`Told Control4 LIGHT_BRIGHTNESS_CHANGED {...}`, `LIGHT_COLOR_CHANGED`, the
  changing reports and capabilities), beside the commands it receives. The scene
  agent judges whether a scene is active from these reports.

## v2026111917 - 2026-11-21

### Fixed

- MQTT Light: Composer's "Error setting default color rate from driver" (Minimum
  and Maximum 0.000). The driver declared no color and no color temperature, so
  Composer never set up the light's color fade field and then refused Control4's
  0.75 s default. driver.xml now declares both; at start the light tells
  Control4 what it can really do, as before. Composer reads this when a light is
  added, so lights added earlier may still show the message.

## v2026111916 - 2026-11-21

### Added

- MQTT Light: full Advanced Lighting Scene support (Delay, flash, scene ramps),
  on modes (Preset, Previous, Dim-To-Warm) and Daylight Agent support are back,
  as in v2026111914, with the same capabilities declared.

### Changed

- MQTT Light documentation: after updating, the controller takes the new
  capabilities at a reboot, but Composer keeps those a light had when it was
  added. Lights added before v2026111912 keep working (scene steps with Delay
  run), but are offered in an Advanced Lighting Scene's Add/Remove list only
  once deleted and added again. A scene saved while its lights had full support
  sends them `ACTIVATE_SCENE`, which needs this version. Composer's "Error
  setting default color rate" message on lights without color is harmless.

## v2026111915 - 2026-11-21

### Changed

- MQTT Light: back to v2026111911, the last version confirmed working. The
  Advanced Lighting Scene, on mode and Daylight support of v2026111912 to
  v2026111914 is withdrawn: Composer keeps the capabilities a light had when it
  was added, so lights added before those versions were no longer offered in an
  Advanced Lighting Scene's Add/Remove list unless deleted and added again.
  Reboot the controller after updating. A light deleted and added again with
  v2026111912 to v2026111914 may need the same once more to be offered in the
  Add/Remove list.

## v2026111914 - 2026-11-20

### Fixed

- MQTT Light: after v2026111912 no MQTT Light appeared in the Add/Remove list of
  an Advanced Lighting Scene. The light's capabilities now follow the full set a
  light with working Advanced Lighting Scenes declares: `True`/`False` values,
  and `supports_default_on`, `supports_color_stop`, `color_trace_tolerance`,
  `has_fixed_ramp_rate`, `fixed_ramp_rate`, `has_extras`, `disable_flash` and
  `multi_click` declared; fade times up to 65535 ms; color rate behavior 1. The
  light tells the same at runtime. Reboot the controller after updating.

## v2026111913 - 2026-11-20

### Changed

- MQTT Light documentation: after updating, a controller reboot is enough for
  Composer to offer Delay, the on modes and load groups on existing lights
  (confirmed); they do not need to be deleted and added again.

## v2026111912 - 2026-11-20

### Added

- MQTT Light: full Advanced Lighting Scene support. Control4 sends each scene
  (`PUSH_SCENE`) to the light, which runs its steps itself: a **Delay** before
  each step, its brightness and color with their fade times, flash scenes, and
  scene ramps up and down with stop. Any other brightness command ends a scene's
  later steps. Scenes are kept across restarts.
- MQTT Light: on modes. Brightness On Mode Preset and Previous; Color On Mode
  Preset, Previous and Fade (Dim-To-Warm). The light reads them from the proxy
  at start (`GET_SETUP`) and follows every change.
- MQTT Light: Daylight Agent support. The light reports the preset its level and
  color come from (preset id and origin), turns on in the agent's color and
  follows it through the day; a color picked by hand stops the following until
  the next On.

### Changed

- The light now declares full scene support and the on mode capabilities.
  Composer reads these when a light is added: a light added with an earlier
  version may need a controller reboot, or to be deleted and added again, before
  Composer offers Delay and the on modes. v2026111911 is the version to go back
  to if needed.

## v2026111911 - 2026-11-20

### Changed

- MQTT Light documentation: a Zigbee Troubleshooting section with the gateway
  console checks (ZbStatus3, ZbLight, ZbName, ZbForget, link quality), the
  commands to check a light fades by itself, the brightness and color
  temperature order, and how to see what the driver sends.

## v2026111910 - 2026-11-20

### Changed

- Documentation brought up to date: Zigbee lights fade by themselves (fade time
  in their commands, so leave Transition Command Topic empty), when the Fade
  setting applies and why Zigbee lights keep Jump to Target, keypad holds on
  lights that fade by themselves, discovery of Zigbee lights, and load groups
  (Dimmer Load Group; a Switch Load Group takes only lights that cannot dim).

## v2026111909 - 2026-11-19

### Fixed

- MQTT Light: a scene on a Zigbee light (brightness and color temperature
  together) jumped at the start of its fade. Tested on a TS0502B: color
  temperature first, or both at the same moment, jumps; brightness first and
  color temperature 250 ms later is smooth. Lights whose commands carry the fade
  time now send them that way.

## v2026111908 - 2026-11-19

### Added

- MQTT Light: Command Payload placeholders `{hex8}`, `{hex16}` and `{time16}`
  (fade time in tenths of a second); a template with `{time16}` makes the light
  fade by itself with Control4's fade time.
- Zigbee lights behind a Tasmota gateway fade by themselves: picking one fills
  in the standard Zigbee commands with the fade time, `0008!04` (Move to Level
  with On/Off, which also fades on and off) and `0300!0A` (Move to Color
  Temperature), so brightness and color temperature change smoothly in one
  command each instead of in steps. Pick the light again (or set the templates)
  to use it on lights already set up.

## v2026111907 - 2026-11-19

### Fixed

- MQTT Light: a fade started while another was running began from the last
  confirmed level instead of where the light was, so dragging the slider made a
  light jump back up (Dimmer 254) on every step. Fades now start where the
  previous one got to, and the first step goes toward the target instead of
  resending the start.

### Added

- MQTT Light: Fade (Stepped, Jump to Target) for lights without a transition
  topic. Jump to Target sends one command with the final brightness; picking a
  Zigbee light sets it. With it, reports of another level within 2 seconds of a
  command are taken as late and not passed on, so Control4 (and scenes) see the
  level the light ends on. Keypad holds still step, every 500 ms at most.

## v2026111906 - 2026-11-19

### Fixed

- MQTT Light: Composer Pro could still refuse the default brightness and color
  rate ("Value of '0.750' is not valid", Minimum and Maximum 0), for example
  when the light's capabilities changed. The fade time ranges and their 0.75 s
  defaults are now sent on their own before the other capabilities, as well as
  with them, and driver.xml declares the defaults. Lights added before
  v2026102502 may still need to be removed and added again.

## v2026111905 - 2026-11-19

### Added

- MQTT Light: Zigbee Light Type (Auto, Switch, Dimmer, White (CT)), shown for a
  Zigbee light. Auto uses what the broker detected; the others fill in the
  fields for that kind of light whatever the gateway says. Device Notes say when
  the gateway's `ZbLight` type differs.

## v2026111904 - 2026-11-19

### Fixed

- Zigbee discovery kept showing lights as dimmers or switches after an update:
  the saved list was read with the older version, and the gateway was not asked
  again when it reconnected within a minute of an earlier ask (as it does after
  the broker restarts). A gateway is now asked every time it connects, and the
  broker keeps each device's answer and reads it again when it starts.

## v2026111903 - 2026-11-19

### Fixed

- Zigbee discovery read the light type from the wrong `Config` entry. Tasmota
  shows the type set with `ZbLight` on the Level entry (`L01.2`); the `~01.1`
  entry it was read from is something else. Lights set with `ZbLight <light>,2`
  showed as dimmers, and one as a switch. A `ZbLight` answer on the gateway now
  updates the light at once, and Device Notes suggest `ZbLight` for lights
  without a type.
- The broker saves what it learns about Zigbee devices within 2 seconds rather
  than 10, so less is lost when it restarts.

## v2026111902 - 2026-11-19

### Fixed

- Zigbee discovery: a device counts as a light only when it has the On/Off
  cluster. Soil moisture sensors (HOBEIAN ZG-303Z) that Tasmota had marked as a
  light type were offered as dimmers.

## v2026111901 - 2026-11-19

### Added

- MQTT Broker: Zigbee discovery. Every Tasmota is asked `ZbStatus1`; a Zigbee
  gateway's devices are read with `ZbStatus3`, and its lights (light type from
  `ZbLight`, or the On/Off and Level clusters) appear in the MQTT Light's
  Discovered Device list. New Zigbee Devices property and Print, Find and Forget
  Zigbee Devices actions.
- MQTT Light: picking a Zigbee light fills in the `ZbSend` command payloads
  (device named by IEEE address), state topic and value paths (learnt from the
  gateway's messages: SetOption89, 83 and 112), scales and the gateway's
  Online/Offline, and renames the light after the device. Device Notes say when
  `ZbLight` or `ZbName` should be run.

## v2026111900 - 2026-11-19

### Added

- MQTT Light: Command Payload templates for Power, Brightness, Color Temp, Color
  and White (`{value}` is the value), for lights that need the value inside a
  bigger message, such as Tasmota Zigbee `ZbSend`
  (`{"Device":"spot1","Send":{"Dimmer":{value}}}`). The light documentation has
  a Tasmota Zigbee bridge example.

## v2026103100 - 2026-10-31

### Added

- MQTT Fan: Speed Command Payload, an optional template for speed commands
  (`{value}` is the speed value), for devices that need the value inside a
  bigger message, such as Tasmota Zigbee `ZbSend`
  (`{"Device":"STARKVIND","Write":{"IkeaFanMode":{value}}}`).

## v2026103006 - 2026-10-30

### Added

- **MQTT Fan** (`cp_mqtt_fan.c4z`): one MQTT fan as a native Control4 fan, with
  on/off, speeds, preset speed and reverse. Like the MQTT Light, every ability
  comes from a property: power, speed and direction state and command topics
  (Separate Topics), or one JSON state and command topic with keys
  (Zigbee2MQTT). Speed Values (`low,medium,high`, `1,2,3`, `33,66,100`) and a
  Speed Off Value fit any device; Control4 always shows 6 speed levels, and
  Speed Mapping spreads the device's speeds over them. On, Off, Toggle, Speed
  Up, Speed Down and Toggle Direction button links with LED colors.
- Tasmota discovery finds iFans (Sonoff iFan02, iFan03, iFan04): pick one in the
  MQTT Fan's Discovered Device list and every setting is filled in.

## v2026103005 - 2026-10-30

### Added

- MQTT General w Webview: a 24-hour graph for every number, as a small line in
  each tile and as a large chart with times, minimum, average and maximum when a
  tile is tapped. Each point is the average of a 15-minute slot (96 points a
  day). The history is kept in the controller's memory only (about 1.5 KB per
  field, never written to flash) and starts again after a restart or Clear
  Values. The page gets the whole history when it opens and only the newest
  point after that.

## v2026103003 - 2026-10-30

### Changed

- MQTT General w Webview: an empty Title shows no heading (it no longer falls
  back to the driver name), and the Live / Stale / Broker offline status with
  the last update time is at the bottom of the page instead of the top right
  corner.

## v2026103002 - 2026-10-30

### Changed

- MQTT General w Webview: fields that arrive in separate MQTT messages are kept;
  each field keeps its last value instead of the latest message replacing them
  all. Field Order now lists the fields to show: they are always shown, with
  `--` until a value arrives, and fields not listed are not shown (an empty
  Field Order still shows every received field).

### Added

- MQTT General w Webview: a read-only **Received Fields** property with every
  field ever received, and a **Received Fields Action** list with Copy All to
  Field Order (every received field except Hidden Fields) and Clear.

## v2026103001 - 2026-10-30

### Changed

- MQTT Web View is now **MQTT General w Webview**
  (`cp_mqtt_general_webview.c4z`) and is built like Control4's WebView driver: a
  driver with its own Experience button (no longer a combo driver), so it can be
  shown in a room's Comfort menu, or Listen, Watch and Security, on touch
  screens and in the apps. It sends the web view address and icon once the
  button is ready. Delete `cp_mqtt_webview` from projects and add MQTT General w
  Webview; the old file is no longer updated.

## v2026103000 - 2026-10-30

### Added

- MQTT Web View driver (`cp_mqtt_webview.c4z`): the values of one or more MQTT
  topics on a web view that opens from an Experience button on T4 and T5 touch
  screens and in the Control4 iOS and Android apps. JSON payloads such as an
  IKEA VINDSTYRKA in Zigbee2MQTT become one tile per field, with labels, units
  and Good, Fair, Poor or Bad grading for air-quality readings (also on the
  navigator icon). The page is served by the controller from the driver and gets
  its data from the driver, not from MQTT. Optional Control4 variables per
  value, hidden, ordered and relabeled fields, stale data detection, and Values
  Updated, Air Quality Changed and Data Stale events.
- MQTT Broker: connects and updates the web view driver too.

## v2026102900 - 2026-10-29

### Fixed

- MQTT Light could not be added to a Switch Group or other Control4 load group:
  it declared no load group support. It now does, and carries out a group's set
  level, ramp to level, start ramp and stop ramp commands on its own device.
  Delete and re-add existing lights in Composer to pick up the change.

## v2026102600 - 2026-10-26

### Added

- MQTT Thermostat driver (`cp_mqtt_thermostat.c4z`): one MQTT thermostat as a
  Control4 thermostat (thermostatV2). Current temperature, humidity, heat and
  cool setpoints (single setpoint when both use one topic), HVAC mode, power,
  HVAC state and fan mode, each turned on by filling in its topic. Value maps
  for modes and states, payload templates and a temperature multiplier for
  devices such as TuyaMCU thermostats, and Celsius or Fahrenheit per device.

## v2026102511 - 2026-10-25

### Added

- MQTT Shutter driver (`cp_mqtt_shutter.c4z`): one MQTT shutter or blind as a
  Control4 blind, using the same blind proxy protocol as Control4's 2 Relay
  Blinds driver. Position (0-100), open, close and stop; slats with a second
  driver set to Control: Tilt. Separate topics, JSON (Zigbee2MQTT) or Shelly
  Gen2+ RPC. A Discovered Device list with the Tasmota shutters and Shelly
  covers the MQTT Broker driver found; picking one fills in every setting and
  names the driver. Open, Close and Toggle Button Links for keypads (tap to
  move, tap again to stop, hold to move while held) with LED color pickers.
- MQTT Broker: discovery also records Tasmota shutters (shutter relays, tilt)
  and Shelly covers (slat control); the broker updates the shutter driver too.

## v2026102510 - 2026-10-25

### Fixed

- MQTT Broker: Update Drivers could leave the broker itself a version behind.
  Its own update goes to the controller last, and the connection was closed
  right after that last message, which could drop it. The connection now stays
  open until every message is sent.

## v2026102509 - 2026-10-25

### Fixed

- MQTT Broker: Tasmota devices found before v2026102508 showed 0 buttons until
  they announced themselves again. The broker now keeps each discovery message
  and reads it again when it starts, so what a driver update reads from it
  applies at once.

## v2026102508 - 2026-10-25

### Added

- MQTT General: a Discovered Device list with the Tasmota and Shelly devices the
  MQTT Broker driver has found. Picking one creates an Event for each of its
  buttons (Tasmota buttons with `SetOption73 1`, switches with `SetOption114 1`,
  Shelly inputs set to Button), with the State Topic, Value Path and Event Type
  Filter filled in.
- MQTT Broker: Tasmota and Shelly discovery also records buttons and inputs;
  Shelly devices with inputs only (Plus i4) are listed too.
- JSONPath value paths accept filters such as
  `$.params.events[?(@.component=='input:0')].event` and quoted keys.

## v2026102507 - 2026-10-25

### Fixed

- MQTT Light button links now work like Control4's own lights: the ON, OFF and
  Toggle Button Links are bindings 300-302, and the keypad LED colors are chosen
  in the light's Brightness tab (Button and Button Connection Status LED
  Colors), which Composer now shows. Keypads get the colors and the light's
  on/off state on every bound link. This replaces the six color properties of
  v2026102506.

## v2026102506 - 2026-10-25

### Added

- MQTT Light: On, Off and Toggle Button Links in the Connections tab, for keypad
  buttons. A tap turns the light on, off or toggles it; holding dims and
  releasing stops. The keypad LED follows the light, in colors chosen with six
  color pickers in Properties (each link's color while the light is on and while
  it is off).

### Fixed

- MQTT Light: releasing a hold-to-dim right after it started on a light that was
  off could turn the light off instead of leaving it at the lowest level.

## v2026102505 - 2026-10-25

### Added

- Shelly Gen2+ discovery (Plus, Pro, Gen3, Gen4) in the MQTT Broker driver, in
  both modes. When a Shelly connects the driver asks it to announce itself and
  reads its outputs over Shelly RPC. New Shelly Devices property and Print, Find
  and Forget Shelly Devices actions.
- MQTT Light: Payload Mode `Shelly (Gen2+)` for dimmer (`light`), tunable white
  (`cct`), `rgb`, `rgbw` and relay (`switch`) outputs, controlled with
  `<Type>.Set` over RPC, with fades on the device. Shelly outputs appear in the
  device list next to Tasmota's; picking one fills in the settings and names the
  light after the Shelly.

### Changed

- MQTT Light: the Tasmota Device and Tasmota Notes properties are now Discovered
  Device and Device Notes. A Tasmota device already chosen stays chosen.

## v2026102504 - 2026-10-25

### Fixed

- Fixed Composer Pro refusing the MQTT Light's default color rate ("Value of
  '0.750' is not valid", with Minimum and Maximum 0). The light now sends its
  brightness and color fade time range with every capability update, which
  Composer otherwise reads as 0 to 0.

## v2026102503 - 2026-10-25

### Added

- MQTT Light and MQTT General connect themselves to the MQTT Broker driver; no
  binding to make in Composer. A light added before the broker is connected by
  the broker when it starts. Bindings made by hand are left alone.
- Picking a Tasmota Device renames the MQTT Light after it (the Tasmota
  DeviceName, or the output's FriendlyName on devices with several outputs).
- Update Drivers reports in the log whether the update worked: after the drivers
  restart, `Update to vX succeeded`, or `FAILED` with the drivers that are still
  on another version. Errors reaching GitHub are logged too.

## v2026102502 - 2026-10-25

### Fixed

- Fixed Composer Pro refusing the MQTT Light's Default Brightness Rate ("Value
  of '0.750' is not valid"). The light declared a 3600 s maximum brightness and
  color fade time, which Composer reads as a 16-bit number and so as negative.
  The maximum is now 32.7 s; keypad click and hold rates are not affected.

## v2026102501 - 2026-10-25

### Fixed

- Fixed automatic updates missing a new release. The updater took the first
  release GitHub listed as the newest, but GitHub does not list releases in
  version order (v20261030 came before v2026102500), so controllers stayed on
  the old drivers. It now picks the release with the highest version.

## v2026102500 - 2026-10-25

### Added

- Added Tasmota discovery. The MQTT Broker driver finds Tasmota devices in both
  modes and keeps the list across restarts; its Print Tasmota Devices action
  shows them. The MQTT Light driver has a new **Tasmota Device** list: picking a
  light or relay fills in every setting, including the right `POWER<n>`, split
  RGB and white lights (`SetOption37`) and one dimmer per channel
  (`SetOption68`). The light follows the device if its topic changes later.

### Fixed

- Fixed the release notes of v20261030 leaving out two fixes it already
  contained: MQTT General temperature sensor items now update a bound
  thermostat, and sensor and number variable items ignore `nan` and `inf`
  payloads, keeping the last good value.

## v20261030 - 2026-10-25

### Added

- Added the MQTT Light driver, a native Control4 light (light_v2) for one MQTT
  light. Its abilities follow the topics you fill in: on/off, dimmer, color
  temperature, full color (RGB, Hex, HSB, HS or XY), an RGBW white channel and
  device-side fades. Works with separate plain topics (Tasmota, ESPHome) or a
  single JSON state/command topic (Zigbee2MQTT).
- Added a built-in MQTT broker to the MQTT Broker driver. With **Broker Mode**
  set to `Built-in`, the controller is the broker: Tasmota and other MQTT
  devices connect to it on port 3883, with no separate broker needed. The MQTT
  Light and MQTT Universal drivers work the same in both modes. New actions
  Print Clients, Print Retained, Print Report and Reset Statistics show what is
  connected.
- Added State Request Topic to the MQTT Light driver. It asks the device for its
  full state when the broker connects and when the device comes online, so a
  light shows the right state after a controller restart.

### Changed

- The MQTT drivers are now published by Control Pro and update from
  github.com/krishy2/control4-mqtt. DriverCentral licensing has been removed.
- The drivers are now fully independent of other MQTT driver suites and can be
  installed next to them in the same project: new file names
  (`cp_mqtt_broker.c4z`, `cp_mqtt_general.c4z`, `cp_mqtt_light.c4z`) and their
  own connection type. MQTT Universal is renamed **MQTT General**. Because the
  file names changed, these are new drivers to Composer: add them to the project
  again and remove the previous ones.
- The MQTT Light documentation reads the Tasmota power state from
  `stat/<topic>/RESULT` and explains `POWER<n>` for Tasmota devices with more
  than one load.

### Fixed

- Fixed an automatic update sometimes leaving companion drivers on the previous
  version until the next update, which could make them stop responding in the
  meantime.
- Fixed an MQTT event leaving a bound light stalled part way through a ramp
  instead of toggling it. Event button links now send the same command pair a
  Control4 keypad sends for a tap.
- Fixed the Device Available, Device Unavailable and event item Triggered events
  leaving the device's name out of their script title in Composer Pro. The title
  now names the device.

## v20260415 - 2026-04-15

### Fixed

- Fixed MQTT Broker auto-reconnect reliability.

## v20260414 - 2026-04-14

### Fixed

- Fixed MQTT Universal variables losing their programming "Set Variable"
  callback after the first inbound MQTT message on the variable's state topic.

- Fixed MQTT Universal BOOL variables not toggling reliably from programming due
  to incorrect serialization to Control4.

- Fixed MQTT Universal variables losing their writable state after a controller
  reboot or driver reload.

- Fixed automatic driver updates not working when the leader instance is removed
  from the project.

## v20260217 - 2026-02-17

### Changed

- Broker properties (Automatic Updates, Update Channel) now automatically sync
  across all MQTT Broker driver instances.
- Temperature conversions (Fahrenheit/Celsius) now use single decimal precision
  instead of rounding to the nearest integer or half degree.

### Fixed

- Fixed variable restore order during driver initialization on controller
  reboot.

## v20260120 - 2026-01-27

### Fixed

- Fixed incorrect DriverCentral product ID in MQTT Universal driver.

## v20260120 - 2026-01-20

### Fixed

- Fixed consumer bindings (e.g., BUTTON_LINK for Event entities) not restoring
  their connections on controller reboot. The bindings module now tracks
  connection info and automatically re-establishes consumer binding connections
  when bindings are restored.

## v20260119 - 2026-01-19

### Added

- Added Event entity type to MQTT Universal driver for receiving MQTT events and
  triggering Control4 buttons/keypads.

### Changed

- Updated MQTT Broker documentation to include Programming section with events
  and conditionals.
- Updated MQTT Universal documentation to include missing read-only properties
  and BUTTON_LINK binding information.

### Removed

- Removed deprecated MQTT Switch, MQTT Contact, and MQTT Button drivers.

## v20260117 - 2026-01-17

### Added

- Added the MQTT Universal driver for managing multiple MQTT devices from a
  single driver instance. Supports relays, contacts, buttons, variables, and
  sensors with features including:
  - Keypad button linking for MQTT buttons
  - Device availability conditionals and events
  - State variables for relay and contact items
  - JSONPath value extraction for complex JSON payloads
- Added "Broker Connected" conditional and events to the MQTT Broker driver.

### Deprecated

- Deprecated the MQTT Switch, MQTT Contact, and MQTT Button drivers. Use MQTT
  Universal instead. This is the terminal release for these drivers.

## v20251229 - 2025-12-29

### Added

- Initial Release.
