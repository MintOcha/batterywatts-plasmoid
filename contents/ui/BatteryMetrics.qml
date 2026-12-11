import QtQuick
import org.kde.plasma.plasma5support as Plasma5Support

Item {
    id: metrics

    visible: false
    width: 0
    height: 0

    property var batteryEntries: []
    property string batteryStatus: "Unknown"
    property bool noBattery: false
    property int probeIdx: 0
    property string batteryPath: ""
    property bool upowerFallback: false
    property string upowerPath: ""
    property real upowerRateW: NaN

    property real watts: NaN
    property real powerNowW: NaN
    property real energyNowWh: NaN
    property real energyFullWh: NaN
    property real chargeNowAh: NaN
    property real chargeFullAh: NaN
    property real voltageV: NaN
    property real currentA: NaN

    readonly property var pollFiles: [
        "power_now",
        "energy_now",
        "energy_full",
        "charge_now",
        "charge_full",
        "voltage_now",
        "current_now",
        "status"
    ]

    Plasma5Support.DataSource {
        id: batterySource
        engine: "executable"
        connectedSources: []
        interval: 0

        onNewData: (source, data) => {
            var out = String(data["stdout"] || "").trim()
            metrics.handleSource(source, out)
            disconnectSource(source)
        }
    }

    function rediscover() {
        batteryPath = ""
        noBattery = false
        batteryEntries = []
        probeIdx = 0
        upowerFallback = false
        upowerPath = ""
        upowerRateW = NaN
        resetReadings()
        batterySource.connectSource("ls /sys/class/power_supply/")
    }

    function refresh() {
        if (upowerFallback) {
            queryUpower()
            return
        }

        if (batteryPath === "") {
            if (batteryEntries.length === 0 || noBattery) {
                rediscover()
            }
            return
        }

        for (var i = 0; i < pollFiles.length; i++) {
            batterySource.connectSource("cat " + batteryPath + "/" + pollFiles[i])
        }
    }
    function handleSource(source, output) {
        if (source === "ls /sys/class/power_supply/") {
            batteryEntries = output.split(/\s+/).filter(function(entry) {
                return entry.length > 0
            })
            noBattery = batteryEntries.length === 0
            if (!noBattery) {
                probeIdx = 0
                probeNext()
            } else {
                queryUpower()
            }
            return
        }

        if (source.includes("/type")) {
            if (output === "Battery") {
                batteryPath = "/sys/class/power_supply/" + batteryEntries[probeIdx]
                refresh()
                return
            }

            probeIdx++
            if (probeIdx < batteryEntries.length) {
                probeNext()
            } else {
                queryUpower()
            }
            return
        }

        if (source === upowerEnumerateCommand()) {
            handleUpowerEnumerate(output)
            return
        }

        if (source === upowerPropertyCommand("EnergyRate")) {
            upowerRateW = parseFloat(String(output).split(/\s+/)[1])
            if (!isFinite(upowerRateW)) upowerRateW = NaN
            applyUpowerReading()
            return
        }

        if (source === upowerPropertyCommand("State")) {
            batteryStatus = upowerStatus(parseInt(String(output).split(/\s+/)[1], 10))
            applyUpowerReading()
            return
        }

        updateReading(source, output)
    }

    function probeNext() {
        batterySource.connectSource("cat /sys/class/power_supply/" + batteryEntries[probeIdx] + "/type")
    }

    function handleNoBattery() {
        noBattery = true
        upowerFallback = false
        batteryStatus = "Desktop"
        watts = NaN
        powerNowW = NaN
    }

    function upowerEnumerateCommand() {
        return "busctl --system call org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower EnumerateDevices"
    }

    function upowerPropertyCommand(propertyName) {
        return "busctl --system get-property org.freedesktop.UPower " + upowerPath + " org.freedesktop.UPower.Device " + propertyName
    }

    function queryUpower() {
        batterySource.connectSource(upowerEnumerateCommand())
    }

    function handleUpowerEnumerate(output) {
        var quotedPaths = output.match(/"([^"]+)"/g) || []
        var foundPath = ""
        for (var i = 0; i < quotedPaths.length; i++) {
            var candidate = quotedPaths[i].slice(1, -1)
            if (candidate.indexOf("battery") !== -1) {
                foundPath = candidate
                break
            }
        }

        if (foundPath === "") {
            handleNoBattery()
            return
        }

        upowerPath = foundPath
        upowerFallback = true
        noBattery = false
        batteryPath = foundPath
        batterySource.connectSource(upowerPropertyCommand("EnergyRate"))
        batterySource.connectSource(upowerPropertyCommand("State"))
    }

    function upowerStatus(state) {
        if (state === 1 || state === 5) return "Charging"
        if (state === 2) return "Discharging"
        if (state === 4) return "Full"
        return "Unknown"
    }

    function applyUpowerReading() {
        if (isFinite(upowerRateW) && upowerRateW > 0) {
            watts = upowerRateW
        } else if (batteryStatus === "Full" && isFinite(upowerRateW) && upowerRateW === 0) {
            watts = 0
        } else {
            watts = NaN
        }
    }

    function resetReadings() {
        watts = NaN
        powerNowW = NaN
        energyNowWh = NaN
        energyFullWh = NaN
        chargeNowAh = NaN
        chargeFullAh = NaN
        voltageV = NaN
        currentA = NaN
        batteryStatus = "Unknown"
    }
    function updateReading(source, output) {
        if (source.includes("power_now")) {
            var powerRaw = parseFloat(output)
            powerNowW = isFinite(powerRaw) ? Math.abs(powerRaw) / 1000000 : NaN
            recalculateWatts()
            return
        }

        if (source.includes("energy_now")) {
            energyNowWh = toMegaUnit(output)
            return
        }

        if (source.includes("energy_full")) {
            energyFullWh = toMegaUnit(output)
            return
        }

        if (source.includes("charge_now")) {
            chargeNowAh = toMegaUnit(output)
            return
        }

        if (source.includes("charge_full")) {
            chargeFullAh = toMegaUnit(output)
            return
        }

        if (source.includes("voltage_now")) {
            voltageV = toMegaUnit(output)
            recalculateWatts()
            return
        }

        if (source.includes("current_now")) {
            currentA = toMegaUnit(output)
            recalculateWatts()
            return
        }
        if (source.includes("status")) {
            batteryStatus = output
        }
    }

    function formattedRemainingTime() {
        if (batteryStatus === "Full") return "Charged"
        if (batteryStatus !== "Charging" && batteryStatus !== "Discharging") return batteryStatus

        var hours = remainingHours()
        if (hours < 0) return "--:--"

        return formatDuration(Math.round(hours * 3600))
    }

    function formatDuration(totalSeconds) {
        var wholeHours = Math.floor(totalSeconds / 3600)
        var minutes = Math.floor((totalSeconds % 3600) / 60)
        var seconds = totalSeconds % 60

        if (wholeHours > 0) {
            return wholeHours + "h " + minutes + "m " + seconds + "s"
        }

        if (minutes > 0) {
            return minutes + "m " + seconds + "s"
        }

        return seconds + "s"
    }

    function toMegaUnit(output) {
        var raw = parseFloat(output)
        return isFinite(raw) ? raw / 1000000 : NaN
    }
    function recalculateWatts() {
        var absCurrent = Math.abs(currentA)
        var absVoltage = Math.abs(voltageV)
        var fallbackWatts = (isFinite(absCurrent) && isFinite(absVoltage) && absVoltage > 0)
            ? (absCurrent * absVoltage)
            : NaN

        if (isFinite(powerNowW) && powerNowW > 0) {
            watts = powerNowW
            return
        }

        if (isFinite(fallbackWatts) && fallbackWatts > 0) {
            watts = fallbackWatts
            return
        }

        if (isFinite(powerNowW) && powerNowW === 0) {
            watts = 0
            return
        }

        if (isFinite(fallbackWatts) && fallbackWatts === 0) {
            watts = 0
            return
        }

        watts = NaN
    }


    function remainingHours() {
        var powerWatts = currentPowerWatts()
        if (noBattery || batteryPath === "" || powerWatts <= 0) return -1
        if (batteryStatus === "Full") return 0

        var nowWh = currentEnergyWh()
        if (nowWh < 0) return -1

        if (batteryStatus === "Charging") {
            var fullWh = fullEnergyWh()
            if (fullWh > nowWh) {
                return (fullWh - nowWh) / powerWatts
            }
        }

        return nowWh / powerWatts
    }

    function currentPowerWatts() {
        if (isFinite(watts) && watts > 0) return watts
        var absCurrent = Math.abs(currentA)
        if (isFinite(absCurrent) && absCurrent > 0 && isFinite(voltageV) && voltageV > 0) {
            return absCurrent * voltageV
        }
        return -1
    }

    function currentEnergyWh() {
        if (isFinite(energyNowWh) && energyNowWh >= 0) return energyNowWh
        var absCharge = Math.abs(chargeNowAh)
        if (isFinite(absCharge) && absCharge >= 0 && isFinite(voltageV) && voltageV > 0) {
            return absCharge * voltageV
        }
        return -1
    }

    function fullEnergyWh() {
        if (isFinite(energyFullWh) && energyFullWh >= 0) return energyFullWh
        var absCharge = Math.abs(chargeFullAh)
        if (isFinite(absCharge) && absCharge >= 0 && isFinite(voltageV) && voltageV > 0) {
            return absCharge * voltageV
        }
        return -1
    }
}
