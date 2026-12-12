<!-- Copyright 2026 Control Pro. All rights reserved. -->

<style>
@media print {
   .noprint {
      visibility: hidden;
      display: none;
   }
   * {
        -webkit-print-color-adjust: exact;
        print-color-adjust: exact;
    }
}
</style>

<img alt="MQTT" src="./images/header.png" width="500"/>

______________________________________________________________________

# <span style="color:#660066">Overview</span>

> DISCLAIMER: This software is neither affiliated with nor endorsed by either
> Control4 or MQTT.

The MQTT Irrigation driver turns a plain Tasmota relay board (Sonoff 4CH and the
like) into an irrigation controller for 24VAC valves. The driver is the brain:
it runs the zones, programs and sequences, and adjusts run times to the weather
forecast. Tasmota only switches the relays.

Safety does not depend on Control4 staying up:

- The driver sends both ON and OFF for every run.
- Tasmota's **PulseTime** is set to the **Max Run Minutes** on every relay: a
  valve closes by itself if the controller, the broker or Wi-Fi is gone.
- Tasmota's **PowerOnState 0**: after a reboot or power loss the relays come
  back OFF. The driver then decides whether to resume the interrupted run.

# <span style="color:#660066">Index</span>

<div style="font-size: small">

- [System Requirements](#system-requirements)
- [Installer Setup](#installer-setup)
  - [Driver Installation](#driver-installation)
  - [Tasmota Setup](#tasmota-setup)
  - [Driver Properties](#driver-properties)
  - [Actions](#actions)
  - [Programming](#programming)
- [Support](#support)
- [Changelog](#changelog)

</div>

# <span style="color:#660066">System Requirements</span>

- Control4 OS 3.3+
- MQTT Broker driver installed (built-in or external broker)
- A Tasmota relay board connected to that broker
- For the weather adjustment: Internet access from the controller to
  `api.open-meteo.com`

# <span style="color:#660066">Installer Setup</span>

## Driver Installation

1. Install the MQTT Broker driver and choose its mode (see its documentation).
1. Install `cp_mqtt_irrigation.c4z` and add one **MQTT Irrigation** per relay
   board. It connects itself to the MQTT Broker driver.
1. Pick the board in **Discovered Device**, or type its **Tasmota Topic**.

## Tasmota Setup

1. Point the board's MQTT at the broker (built-in broker: the controller's IP,
   port `3883`).
1. Optional: give each relay a Friendly Name (Configuration → Other). The driver
   uses them as zone names.
1. Nothing else: with **Apply Safety Settings** on, the driver sets
   `PulseTime<n>` and `PowerOnState 0` every time the board connects, and shows
   what the board reports in **Safety Status**.

Wire one valve per relay: 24VAC common to every valve, 24VAC hot through each
relay's COM/NO to its valve.

## Driver Properties

### Status (read-only)

- **Watering** - zones on now and the time left (`Lawn 4:12 left, 2 queued`).
- **Current Program** - the program running now.
- **Rain Delay Until** - when the rain delay ends.
- **Safety Status** - `OK (cap 60 min, PowerOnState 0)`, or what is wrong
  (`PulseTime2 off`, `PowerOnState 3 (want 0)`).
- **Program Errors** - program settings that could not be read.

### Device

- **Discovered Device** - Tasmota boards the MQTT Broker found. Picking one
  fills in the topic, the zone count (one zone per relay) and empty zone names
  from the relays' Friendly Names.
- **Tasmota Topic** / **Full Topic** - for a board typed in by hand.
- **Zone Count** [ 1 - 8 ] / **Zone 1..8 Name**.

### Safety

- **Max Run Minutes** \[ 1 - 1080, **_60_** \] - the longest any zone may run.
  Longer runs are cut to it. It is also the PulseTime on the board.
- **Apply Safety Settings** \[ **_Yes_** | No \] - set PulseTime and
  PowerOnState 0 on the board whenever it connects.
- **Resume After Device Restart** \[ **_Yes_** | No \] - when the board comes
  back from a restart in the middle of a run, switch the zone on again for the
  time that is left (if at least a minute). With No, the run ends.

Several zones may run at the same time when started by hand or by programming. A
program runs its zones one after another.

### Programs

Four programs, each with:

- **Enabled** \[ Yes | **_No_** \]
- **Name**
- **Start Times** - `HH:MM`, comma separated: `06:00,19:30`.
- **Days** - `Daily`, `Odd`, `Even`, or weekdays: `Mon,Wed,Fri`.
- **Zones** - the run order as `zone=minutes`: `1=10,2=15,3=5`. A zone may
  appear more than once for cycle and soak: `1=5,2=5,1=5,2=5`.
- **Weather Adjust** \[ **_Yes_** | No \] - follow the weather adjustment and
  weather skips.

**Zone Gap Seconds** \[ **_5_** \] is the pause between zones, so one valve is
closed before the next opens.

A program due while another is running is queued after it. A scheduled start is
skipped (event **Program Skipped**) during a rain delay, a weather skip, or
while the board is offline. A start missed while the controller was off is not
made up.

### Weather

The forecast comes from [Open-Meteo](https://open-meteo.com) every 3 hours.

- **Weather Enabled** \[ Yes | **_No_** \]
- **Latitude** / **Longitude** - of the site.
- **Reference ET0 mm per day** \[ **_5_** \] - the reference evapotranspiration
  (FAO-56 ET0) the program times are set for. Today's ET0 divided by this is the
  adjustment: with 5, a 4 mm day waters 80%, a 7 mm day 140%.
- **Min / Max Adjustment Percent** \[ **_30_** / **_150_** \]
- **Rain Skip mm** \[ **_6_** \] - skip when yesterday's rain plus today's
  forecast reach this. 0 = never.
- **Freeze Skip C** \[ **_2_** \] - skip when today's minimum is below this.
  Empty = never.
- **Weather Today**, **Weather Adjustment**, **Weather Updated** (read-only).

> Open-Meteo's free API is for non-commercial use. A commercial installation
> needs an Open-Meteo API plan.

## Actions

- **Stop All** - stop every zone and empty the program queue.
- **Test Zones (1 min each)** - run every zone for a minute, one after another,
  to check the wiring.
- **Apply Safety Settings** - send PulseTime and PowerOnState 0 now.
- **Refresh Weather** - fetch the forecast now.
- **Print Status** - print the state, safety, weather and programs to the Lua
  output.

## Programming

### Commands

- **Start Zone** (zone, minutes)
- **Stop Zone** (zone)
- **Stop All**
- **Run Program** (program, ignore weather and rain delay)
- **Set Rain Delay** (hours) / **Clear Rain Delay**

### Events

Zone Started, Zone Stopped, Program Started, Program Finished, Program Skipped,
Device Online, Device Offline.

### Variables

`WATERING`, `ACTIVE_ZONES`, `CURRENT_PROGRAM`, `REMAINING_SECONDS`,
`DEVICE_ONLINE`, `RAIN_DELAY`, `WEATHER_ADJUST_PERCENT`, `WEATHER_SKIP`,
`LAST_ZONE` (the zone of the last Zone Started or Stopped event) and `ZONE_1_ON`
... `ZONE_8_ON`.

# <span style="color:#660066">Support</span>

If you have any questions or issues integrating this driver with Control4, you
can file an issue on GitHub:

https://github.com/krishy2/control4-mqtt/issues/new

<!-- #embed-changelog -->
