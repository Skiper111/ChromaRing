import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.SensorHistory;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;
import Toybox.Weather;
import Toybox.Position;

// Design v4: 4-segment ring (rounded ends) with a parameter icon before each scale,
// time in the centre, date + battery above it, status icons on top,
// two items + chart below. Everything is user-selectable through the project settings
// (Slot1-4, Top1-3, StatA/StatB, Chart, fonts).
class ChromaRingView extends WatchUi.WatchFace {

    // ================= POSITION OFFSETS (pixels) =================
    // X: + moves right, - moves left.   Y: + moves down, - moves up.
    private const OFF_RING_X   = 0;   private const OFF_RING_Y   = 0;   // 4-segment ring + its icons
    private const OFF_STATUS_X = 0;   private const OFF_STATUS_Y = 0;   // top row of icons (Top1-3)
    private const OFF_DATE_X   = 0;   private const OFF_DATE_Y   = 0;   // date + battery block
    private const OFF_TIME_X   = 0;   private const OFF_TIME_Y   = 0;   // time
    private const OFF_STATS_X  = 0;   private const OFF_STATS_Y  = 0;   // two items under the time (StatA/StatB)
    private const OFF_CHART_X  = 0;   private const OFF_CHART_Y  = 0;   // bottom chart / sun / weather
    // Size of the whole face relative to the screen. Lower = smaller, further from the bezel.
    private const FACE_SCALE = 0.98;
    // Round end caps: 0 = exact. If the caps look bigger than the arc, set -1; if the arc corners stick out, set 1.
    private const CAP_RADIUS_DELTA = -1;
    // Background glow: brightness 0.0 .. 1.0 and cell size in px (smaller = smoother, but more memory)
    private const GLOW_STRENGTH = 0.45;    // brightness 0.0 .. 1.0
    private const GLOW_RINGS = 48;          // radial smoothness (more = smoother, heavier)
    private const GLOW_SEGMENTS = 48;       // angular smoothness (more = smoother, heavier)
    // =============================================================

    // Colours
    private const ICON_COLOR  = 0xB8BEC7;   // all icons: soft pastel grey
    private const ICON_DIM    = 0x444A52;   // same icon when inactive
    private const TEXT_COLOR  = 0xFFFFFF;
    private const GRAY        = 0x9A9AA2;
    private const TRACK_COLOR = 0x2A2D33;

    private var _sleeping as Boolean = false;
    private var _gs as Float = 1.0;             // screen scale (width / 454)
    private var _cx as Number = 0;
    private var _cy as Number = 0;
    private var _R as Number = 0;               // ring radius (centre line of the scale)
    private var _pw as Number = 10;             // scale thickness (always even)
    private var _pen as Number = 2;             // pen width of the icon being drawn
    private var _sc as Float = 1.0;             // design scale (ring radius / 142)
    private var _bb as Number or Null = null;   // last known body battery value

    function initialize() {
        WatchFace.initialize();
    }

    function onEnterSleep() as Void {
        _sleeping = true;
        WatchUi.requestUpdate();
    }

    function onExitSleep() as Void {
        _sleeping = false;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        _gs = w / 454.0;
        _cx = w / 2;
        _cy = h / 2;
        var outer = _cx * FACE_SCALE;                  // outer edge of the scale
        _pw = (n(outer * 0.066) / 2) * 2;               // even, so round caps match the arc exactly
        if (_pw < 4) { _pw = 4; }
        _R = n(outer - _pw / 2);
        _sc = _R / 142.0;

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        if (!_sleeping && Application.Properties.getValue("BgGlow") == true) {
            drawGlow(dc);
        }

        drawDateBlock(dc, w, h, !_sleeping);
        drawTime(dc, w, h);

        // Always-on / low-power mode: time + date only
        if (_sleeping) {
            return;
        }

        drawSegments(dc);
        drawSegmentIcons(dc);

        // top row: 3 user-selectable icons
        drawRow(dc, [prop("Top1", 8), prop("Top2", 9), prop("Top3", 10)],
                _cx + OFF_STATUS_X, _cy - n(_R * 0.62) + OFF_STATUS_Y,
                n(9 * _sc), n(8 * _sc), (h * 0.045).toNumber(), w);
        // row under the time: 2 user-selectable items
        drawRow(dc, [prop("StatA", 2), prop("StatB", 1)],
                _cx + OFF_STATS_X, _cy + n(_R * 0.4) + OFF_STATS_Y,
                n(8 * _sc), n(20 * _sc), (h * 0.08).toNumber(), w);

        drawBottom(dc, w, h);
    }

    // =====================================================
    //  Settings + fonts
    // =====================================================

    private function n(v as Numeric) as Number {
        return Math.round(v).toNumber();
    }

    private function prop(key as String, def as Number) as Number {
        var v = Application.Properties.getValue(key);
        if (v instanceof Number) {
            return v as Number;
        }
        return def;
    }

    // style: 0 = Garmin built-in, 1 = Roboto condensed bold, 2 = Roboto regular, 3 = Roboto condensed light,
    //        4 = Bionic bold, 5 = Bionic regular, 6 = Swiss 721. (8, 9 = numeric Garmin fonts, only for time)
    // If a font doesn't exist the next one in the list is used.
    private function faces(style as Number) as Array {
        if (style == 2) { return ["RobotoRegular", "BionicRegular", "Swiss721Regular"]; }
        if (style == 3) { return ["RobotoCondensedRegular", "RobotoRegular", "BionicRegular"]; }
        if (style == 4) { return ["BionicBold", "RobotoCondensedBold", "Swiss721Regular"]; }
        if (style == 5) { return ["BionicRegular", "RobotoRegular", "Swiss721Regular"]; }
        if (style == 6) { return ["Swiss721Regular", "RobotoRegular", "BionicRegular"]; }
        return ["RobotoCondensedBold", "BionicBold", "Swiss721Bold"];
    }

    // Largest vector font (<= startSize) in which txt fits maxW; otherwise `fallback`.
    private function pickFont(dc as Dc, txt as String, style as Number, startSize as Number,
                              maxW as Number, minSize as Number, fallback) {
        if (style == 0 || !(Graphics has :getVectorFont)) {
            return fallback;
        }
        var f = null;
        var size = startSize;
        while (size >= minSize) {
            f = Graphics.getVectorFont({:face => faces(style), :size => size});
            if (f == null) {
                return fallback;
            }
            if (dc.getTextWidthInPixels(txt, f) <= maxW) {
                return f;
            }
            size -= 2;
        }
        return (f != null) ? f : fallback;
    }

    // key = name of the font property (DateFont, RingFont, ItemFont, SunFont)
    private function textFont(dc as Dc, txt as String, size as Number, maxW as Number, key as String) {
        return pickFont(dc, txt, prop(key, 1), size, maxW, 8, Graphics.FONT_XTINY);
    }

    private function timeFont(dc as Dc, txt as String, h as Number, maxW as Number) {
        var style = prop("TimeFont", 1);
        if (style >= 8) {                                  // built-in numeric Garmin fonts
            var first = (style == 8) ? Graphics.FONT_NUMBER_THAI_HOT : Graphics.FONT_NUMBER_HOT;
            var nf = [first, Graphics.FONT_NUMBER_MEDIUM, Graphics.FONT_NUMBER_MILD];
            for (var j = 0; j < 3; j++) {
                if (dc.getTextWidthInPixels(txt, nf[j]) <= maxW) {
                    return nf[j];
                }
            }
            return nf[2];
        }
        if (style != 0) {
            var f = pickFont(dc, txt, style, (h * 0.34).toNumber(), maxW, 24, null);
            if (f != null) {
                return f;
            }
        }
        var fonts = [Graphics.FONT_NUMBER_THAI_HOT, Graphics.FONT_NUMBER_HOT,
                     Graphics.FONT_NUMBER_MEDIUM, Graphics.FONT_NUMBER_MILD];
        for (var i = 0; i < 4; i++) {
            if (dc.getTextWidthInPixels(txt, fonts[i]) <= maxW) {
                return fonts[i];
            }
        }
        return fonts[3];
    }

    // =====================================================
    //  Date + battery (one block, centred) and time
    // =====================================================

    private function drawDateBlock(dc as Dc, w as Number, h as Number, withBattery as Boolean) as Void {
        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        var date = Lang.format("$1$ $2$", [info.day_of_week, info.day]);
        var f = textFont(dc, date, (h * 0.08).toNumber(), (w * 0.5).toNumber(), "DateFont");
        var y = _cy - n(_R * 0.37) + OFF_DATE_Y;
        var left = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;

        if (!withBattery) {
            dc.setColor(GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(_cx + OFF_DATE_X, y, f, date,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        var bat = System.getSystemStats().battery;
        var pct = bat.toNumber().toString() + "%";
        var fh = dc.getFontHeight(f);
        var batH = n(fh * 0.55);
        if (batH < 8) { batH = 8; }
        var batW = n(batH * 1.8);
        var nubW = n(batH * 0.18);
        if (nubW < 2) { nubW = 2; }
        var gap = n(14 * _sc);
        var gap2 = n(6 * _sc);

        var dateW = dc.getTextWidthInPixels(date, f);
        var pctW = dc.getTextWidthInPixels(pct, f);
        var total = dateW + gap + batW + nubW + gap2 + pctW;
        var x = _cx - total / 2 + OFF_DATE_X;

        dc.setColor(TEXT_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, f, date, left);
        x += dateW + gap;

        dc.setColor(ICON_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        dc.drawRoundedRectangle(x, y - batH / 2, batW, batH, n(batH * 0.25));
        dc.fillRectangle(x + batW, y - batH / 6, nubW, batH / 3 + 1);
        var fillW = n((batW - 4) * bat / 100.0);
        if (fillW > 0) {
            dc.fillRectangle(x + 2, y - batH / 2 + 2, fillW, batH - 4);
        }
        x += batW + nubW + gap2;

        dc.setColor(TEXT_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, f, pct, left);
    }

    private function drawTime(dc as Dc, w as Number, h as Number) as Void {
        var clock = System.getClockTime();
        var hour = clock.hour;
        if (!System.getDeviceSettings().is24Hour) {
            hour = hour % 12;
            if (hour == 0) {
                hour = 12;
            }
        }
        var txt = Lang.format("$1$:$2$", [hour.format("%02d"), clock.min.format("%02d")]);
        var font = timeFont(dc, txt, h, (w * 0.6).toNumber());
        dc.setColor(_sleeping ? GRAY : TEXT_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.drawText(_cx + OFF_TIME_X, _cy + n(_R * 0.035) + OFF_TIME_Y, font, txt,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // =====================================================
    //  Ring: 4 segments with rounded ends. Each starts with the parameter icon,
    //  then the scale. Order: top-right, bottom-right, bottom-left, top-left.
    // =====================================================

    private function segColor(i as Number) as Number {
        var keys = ["Color1", "Color2", "Color3", "Color4"];
        return paletteColor(prop(keys[i], i));
    }

    private function paletteColor(idx as Number) as Number {
        var pal = [0xFF4D6D, 0x4DD9AC, 0x4DA3FF, 0xFFC857, 0xFF8A3D, 0xB48CFF,
                   0x4DE1FF, 0xA6E36B, 0xFFFFFF, 0xB8BEC7, 0xFF3B30,
                   0xF4A6B8, 0xFFC4A3, 0xFFE29A, 0xEFF0A0, 0xB6E3C6, 0xA6E3E0,
                   0xA8D1FF, 0xB7B8FF, 0xD2B8F5, 0xE6B8E8, 0xFF9E9E, 0xCFE3F3];
        if (idx < 0 || idx >= pal.size()) {
            return pal[0];
        }
        return pal[idx];
    }

    private function slotId(i as Number) as Number {
        var keys = ["Slot1", "Slot2", "Slot3", "Slot4"];
        var id = prop(keys[i], i);
        if (id > 7 && id != 11) {
            id = 0;
        }
        return id;
    }

    // Smooth arc (drawArc) + a circle of exactly half the arc width at each chosen end.
    // a0/a1 = graphics angles (0 = 3 o'clock, counter-clockwise positive), drawn clockwise a0 -> a1.
    private function roundArc(dc as Dc, cx as Number, cy as Number, r as Number,
                              a0 as Number, a1 as Number, pw as Number,
                              capStart as Boolean, capEnd as Boolean) as Void {
        dc.setPenWidth(pw);
        if (a0 != a1) {
            dc.drawArc(cx, cy, r, Graphics.ARC_CLOCKWISE, a0, a1);
        }
        var cr = pw / 2 + CAP_RADIUS_DELTA;
        if (capStart) {
            var p0 = Math.toRadians(a0);
            dc.fillCircle(n(cx + r * Math.cos(p0)), n(cy - r * Math.sin(p0)), cr);
        }
        if (capEnd) {
            var p1 = Math.toRadians(a1);
            dc.fillCircle(n(cx + r * Math.cos(p1)), n(cy - r * Math.sin(p1)), cr);
        }
    }

    private function drawSegments(dc as Dc) as Void {
        var rx = _cx + OFF_RING_X;
        var ry = _cy + OFF_RING_Y;
        var pw = (n(_R * 0.063) / 2) * 2;         // even width
        if (pw < 4) { pw = 4; }

        for (var i = 0; i < 4; i++) {
            var a0 = 73 - i * 90;                 // scale start (graphics angle)
            var a1 = 3 - i * 90;                  // scale end

            var v = getMetric(slotId(i))[0] as Float;
            if (v > 1.0) { v = 1.0; }

            if (v > 0.01) {
                var aEnd = a0 - n((a0 - a1) * v);
                if (aEnd - a1 > 1) {              // remaining part of the track only
                    dc.setColor(TRACK_COLOR, Graphics.COLOR_TRANSPARENT);
                    roundArc(dc, rx, ry, _R, aEnd, a1, pw, false, true);
                }
                dc.setColor(segColor(i), Graphics.COLOR_TRANSPARENT);
                roundArc(dc, rx, ry, _R, a0, aEnd, pw, true, true);
            } else {
                dc.setColor(TRACK_COLOR, Graphics.COLOR_TRANSPARENT);
                roundArc(dc, rx, ry, _R, a0, a1, pw, true, true);
            }
        }
        dc.setPenWidth(1);
    }

    private function drawSegmentIcons(dc as Dc) as Void {
        var s = n(10 * _sc);
        for (var i = 0; i < 4; i++) {
            var id = slotId(i);
            var rad = Math.toRadians(i * 90 + 9);             // clockwise from 12 o'clock
            var x = _cx + OFF_RING_X + n((_R - 10) * Math.sin(rad));
            var y = _cy + OFF_RING_Y - n((_R - 10) * Math.cos(rad));
            var m = getMetric(id);
            var active = !((m[1] as String).equals("--"));
            drawIcon(dc, (id == 11) ? 14 : id, x, y, s, active ? ICON_COLOR : ICON_DIM);
        }
    }

    // One continuous soft haze. The screen is split into thin rings; every ring is drawn as
    // many short arcs whose colour blends smoothly between the four scale colours by angle.
    // Brightness fades from the centre to the edge, so it reads as a blurred glow.
    private function drawGlow(dc as Dc) as Void {
        var keys = ["Color1", "Color2", "Color3", "Color4"];
        var rr = [0.0, 0.0, 0.0, 0.0];
        var gg = [0.0, 0.0, 0.0, 0.0];
        var bb = [0.0, 0.0, 0.0, 0.0];
        for (var i = 0; i < 4; i++) {
            var c = paletteColor(prop(keys[i], i));
            rr[i] = ((c >> 16) & 0xFF).toFloat();
            gg[i] = ((c >> 8) & 0xFF).toFloat();
            bb[i] = (c & 0xFF).toFloat();
        }

        var segs = GLOW_SEGMENTS;
        var rings = GLOW_RINGS;

        // colour of every angular segment: smooth blend between neighbouring scale colours
        // (scale 1 = top right, 2 = bottom right, 3 = bottom left, 4 = top left)
        var sr = new [segs];
        var sg = new [segs];
        var sb = new [segs];
        for (var m = 0; m < segs; m++) {
            var a = (m + 0.5) * 360.0 / segs;                // clockwise from 12 o'clock
            var p = (a - 45.0) / 90.0;
            if (p < 0) { p += 4.0; }
            var i0 = p.toNumber();
            var f = p - i0;
            f = f * f * (3.0 - 2.0 * f);                     // smooth blend
            var i1 = (i0 + 1) % 4;
            i0 = i0 % 4;
            sr[m] = rr[i0] + (rr[i1] - rr[i0]) * f;
            sg[m] = gg[i0] + (gg[i1] - gg[i0]) * f;
            sb[m] = bb[i0] + (bb[i1] - bb[i0]) * f;
        }

        var t = _cx / rings;                                  // ring thickness
        if (t < 2) { t = 2; }

        // centre: average of the four colours
        var cr = ((rr[0] + rr[1] + rr[2] + rr[3]) / 4.0 * GLOW_STRENGTH).toNumber();
        var cg = ((gg[0] + gg[1] + gg[2] + gg[3]) / 4.0 * GLOW_STRENGTH).toNumber();
        var cb = ((bb[0] + bb[1] + bb[2] + bb[3]) / 4.0 * GLOW_STRENGTH).toNumber();
        dc.setColor((cr << 16) | (cg << 8) | cb, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx, _cy, t + 1);

        dc.setPenWidth(t + 2);                                // +2: rings overlap, no gaps
        for (var k = 1; k < rings; k++) {
            var x = (k + 0.5) / rings;                        // 0 = centre, 1 = screen edge
            var g = 1.0 - x * x;
            g = g * g * GLOW_STRENGTH;
            var rad = k * t + t / 2;
            for (var m = 0; m < segs; m++) {
                var a0 = (m * 360) / segs;
                var a1 = ((m + 1) * 360) / segs + 1;          // +1 deg overlap between segments
                dc.setColor(((sr[m] * g).toNumber() << 16) | ((sg[m] * g).toNumber() << 8)
                            | (sb[m] * g).toNumber(), Graphics.COLOR_TRANSPARENT);
                dc.drawArc(_cx, _cy, rad, Graphics.ARC_CLOCKWISE, 90 - a0, 90 - a1);
            }
        }
        dc.setPenWidth(1);
    }

    // [progress 0..1, text]
    private function getMetric(id as Number) as Array {
        var info = ActivityMonitor.getInfo();
        if (id == 0) {                                   // Steps
            return [ratio(info.steps, info.stepGoal), compact(info.steps)];
        } else if (id == 1) {                            // Heart rate
            var hr = getHeartRate();
            if (hr == null) {
                return [0.0, "--"];
            }
            return [ratio(hr, 180), hr.toString()];
        } else if (id == 2) {                            // Calories
            return [ratio(info.calories, 2500), compact(info.calories)];
        } else if (id == 3) {                            // Floors
            if ((info has :floorsClimbed) && info.floorsClimbed != null) {
                var goal = (info has :floorsClimbedGoal) ? info.floorsClimbedGoal : 10;
                return [ratio(info.floorsClimbed, goal), info.floorsClimbed.toString()];
            }
            return [0.0, "--"];
        } else if (id == 4) {                            // Distance, km
            if (info.distance != null) {
                var km = info.distance / 100000.0;
                return [ratio(km, 8.0), km.format("%.1f")];
            }
            return [0.0, "--"];
        } else if (id == 5) {                            // Active minutes (week)
            var am = info.activeMinutesWeek;
            if (am != null) {
                return [ratio(am.total, info.activeMinutesWeekGoal), compact(am.total)];
            }
            return [0.0, "--"];
        } else if (id == 6) {                            // Body Battery
            var bb = getBodyBattery();
            if (bb == null) {
                return [0.0, "--"];
            }
            return [ratio(bb, 100), bb.toString()];
        } else if (id == 11) {                           // Battery
            var b = System.getSystemStats().battery;
            return [b / 100.0, b.toNumber().toString()];
        } else {                                         // Temperature, C
            var t = getTemperature();
            if (t == null) {
                return [0.0, "--"];
            }
            return [ratio(t + 20, 60), t.toString() + "°"];
        }
    }

    // =====================================================
    //  Generic row of items (icon + optional text), centred on cx.
    //  Ids: 0-7 metrics, 8 notifications, 9 bluetooth, 10 weather, 11 battery, 12 empty, 13 alarm.
    //  Inactive items (no notifications, no connection, no data...) keep their place, icon dimmed.
    // =====================================================

    // returns [iconId, text or null, active, weatherKind (-1 = not weather)]
    private function itemOf(id as Number) as Array {
        var ds = System.getDeviceSettings();
        if (id == 8) {                                   // notifications
            var cnt = ds.notificationCount;
            var notificationPresent = (cnt != null && cnt > 0);
            return [10, notificationPresent ? cnt.toString() : null, notificationPresent, -1];
        }
        if (id == 13) {                                  // alarm
            var al = (ds has :alarmCount) ? ds.alarmCount : 0;
            return [15, null, (al != null && al > 0), -1];
        }
        if (id == 9) {                                   // bluetooth
            return [11, null, ds.phoneConnected, -1];
        }
        if (id == 10) {                                  // weather + temperature
            var kind = 2;
            var txt = null;
            var ok = false;
            if ((Toybox has :Weather) && (Weather has :getCurrentConditions)) {
                var c = Weather.getCurrentConditions();
                if (c != null) {
                    ok = true;
                    kind = classify(c.condition);
                    if (c.temperature != null) {
                        txt = c.temperature.toNumber().toString() + "°";
                    }
                }
            }
            return [20, txt, ok, kind];
        }
        if (id == 11) {                                  // battery
            var b = System.getSystemStats().battery;
            return [14, b.toNumber().toString() + "%", true, -1];
        }
        var m = getMetric(id);
        return [id, m[1], !((m[1] as String).equals("--")), -1];
    }

    private function drawRow(dc as Dc, ids as Array, cx as Number, y as Number, s as Number,
                             gap as Number, size as Number, w as Number) as Void {
        var items = [];
        var widths = [];
        var total = 0;
        var tgap = n(5 * _sc);

        for (var i = 0; i < ids.size(); i++) {
            if (ids[i] == 12) {
                continue;
            }
            var it = itemOf(ids[i] as Number);
            var txt = it[1];
            var tf = null;
            var wd = 2 * s;
            if (txt != null) {
                tf = textFont(dc, txt as String, size, (w * 0.3).toNumber(), "ItemFont");
                wd += tgap + dc.getTextWidthInPixels(txt as String, tf);
            }
            items.add([it, tf]);
            widths.add(wd);
            total += wd;
        }
        if (items.size() == 0) {
            return;
        }
        total += gap * (items.size() - 1);

        var x = cx - total / 2;
        for (var j = 0; j < items.size(); j++) {
            var it2 = items[j][0] as Array;
            var tf2 = items[j][1];
            var col = (it2[2] as Boolean) ? ICON_COLOR : ICON_DIM;
            if ((it2[3] as Number) >= 0) {
                drawWeatherIcon(dc, it2[3] as Number, x + s, y, s, col);
            } else {
                drawIcon(dc, it2[0] as Number, x + s, y, s, col);
            }
            if (it2[1] != null) {
                dc.setColor(TEXT_COLOR, Graphics.COLOR_TRANSPARENT);
                dc.drawText(x + 2 * s + tgap, y, tf2, it2[1] as String,
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            }
            x += (widths[j] as Number) + gap;
        }
    }

    // Condition constants are numeric (Toybox.Weather.CONDITION_*)
    private function classify(c as Number or Null) as Number {
        if (c == null) { return 2; }
        if ([0, 23, 40].indexOf(c) >= 0) { return 0; }                                   // clear
        if ([1, 22, 52].indexOf(c) >= 0) { return 1; }                                   // partly cloudy
        if ([3, 11, 13, 14, 15, 24, 25, 26, 27, 31, 45, 49].indexOf(c) >= 0) { return 3; } // rain
        if ([4, 7, 16, 17, 18, 19, 21, 34, 43, 44, 46, 47, 48, 50, 51].indexOf(c) >= 0) { return 4; } // snow
        if ([6, 10, 12, 28].indexOf(c) >= 0) { return 5; }                               // storm
        if ([8, 9, 29, 30, 33, 35, 37, 38, 39].indexOf(c) >= 0) { return 6; }            // fog / haze
        return 2;                                                                        // cloudy
    }

    // =====================================================
    //  Bottom: chart, sunrise / sunset or weather (same pastel grey as the icons)
    // =====================================================

    private function drawBottom(dc as Dc, w as Number, h as Number) as Void {
        var kind = prop("Chart", 0);
        if (kind == 5) {
            return;
        }
        var cx = _cx + OFF_CHART_X;
        var yTop = _cy + n(_R * 0.52) + OFF_CHART_Y;
        var ht = n(_R * 0.22);

        if (kind == 4) {
            drawSunTimes(dc, cx, yTop + ht / 2, w, h);
            return;
        }
        if (kind == 6) {
            drawWeatherBlock(dc, cx, yTop + ht / 2, w, h);
            return;
        }
        var wd = n(_R * 0.72);
        drawChart(dc, cx - wd / 2, yTop, wd, ht, kind, h);
    }

    private function readSeries(kind as Number) as Array {
        var out = [];
        if (!(Toybox has :SensorHistory)) {
            return out;
        }
        var dur = new Time.Duration(kind == 0 ? 10800 : 43200);
        var opts = {:period => dur, :order => SensorHistory.ORDER_OLDEST_FIRST};
        var it = null;

        if (kind == 0 && (SensorHistory has :getHeartRateHistory)) {
            it = SensorHistory.getHeartRateHistory(opts);
        } else if (kind == 1 && (SensorHistory has :getBodyBatteryHistory)) {
            it = SensorHistory.getBodyBatteryHistory(opts);
        } else if (kind == 2 && (SensorHistory has :getStressHistory)) {
            it = SensorHistory.getStressHistory(opts);
        } else if (kind == 3 && (SensorHistory has :getElevationHistory)) {
            it = SensorHistory.getElevationHistory(opts);
        }
        if (it == null) {
            return out;
        }

        var s = it.next();
        while (s != null) {
            if (s.data != null) {
                out.add(s.data.toFloat());
            }
            s = it.next();
        }
        return out;
    }

    private function drawChart(dc as Dc, x0 as Number, y0 as Number, wd as Number, ht as Number,
                               kind as Number, h as Number) as Void {
        var vals = readSeries(kind);
        var cnt = vals.size();

        dc.setPenWidth(1);
        dc.setColor(TRACK_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x0, y0 + ht + 4, x0 + wd, y0 + ht + 4);

        if (cnt < 2) {
            var f = textFont(dc, "--", (h * 0.05).toNumber(), wd, "ItemFont");
            dc.setColor(ICON_DIM, Graphics.COLOR_TRANSPARENT);
            dc.drawText(x0 + wd / 2, y0 + ht / 2, f, "--",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        var m = (cnt > 48) ? 48 : cnt;
        var lo = 0.0;
        var hi = 100.0;
        if (kind == 0 || kind == 3) {                      // auto-range for heart rate / elevation
            lo = vals[0];
            hi = vals[0];
            for (var i = 0; i < cnt; i++) {
                var v = vals[i];
                if (v < lo) { lo = v; }
                if (v > hi) { hi = v; }
            }
            if (hi - lo < 10.0) {
                hi = lo + 10.0;
            }
        }

        var px = new [m];
        var py = new [m];
        for (var i = 0; i < m; i++) {
            var idx = (i * (cnt - 1)) / (m - 1);
            var fr = (vals[idx] - lo) / (hi - lo);
            if (fr < 0.0) { fr = 0.0; }
            if (fr > 1.0) { fr = 1.0; }
            px[i] = x0 + (i * wd) / (m - 1);
            py[i] = y0 + ht - (fr * ht).toNumber();
        }

        dc.setPenWidth(2);
        dc.setColor(ICON_COLOR, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < m - 1; i++) {
            dc.drawLine(px[i], py[i], px[i + 1], py[i + 1]);
        }
        dc.setPenWidth(1);
    }

    private function validLatLon(lat as Numeric, lon as Numeric) as Boolean {
        if (lat < -90 || lat > 90 || lon < -180 || lon > 180) {
            return false;
        }
        return !(lat == 0 && lon == 0);
    }

    // sunrise/sunset coordinates: weather point -> last GPS fix (cached) -> manual settings -> cache.
    private function getLocation() as Position.Location or Null {
        var loc = null;
        if ((Toybox has :Weather) && (Weather has :getCurrentConditions)) {
            var c = Weather.getCurrentConditions();
            if (c != null && (c has :observationLocationPosition)) {
                loc = c.observationLocationPosition;
            }
        }
        if (loc == null) {
            var act = Activity.getActivityInfo();
            if (act != null && act.currentLocation != null) {
                loc = act.currentLocation;
            }
        }
        if (loc != null) {
            var d = loc.toDegrees();
            if (validLatLon(d[0], d[1])) {
                var sl = Application.Storage.getValue("lat");
                var so = Application.Storage.getValue("lon");
                if (sl == null || so == null
                    || ((sl as Float) - d[0]).abs() > 0.01 || ((so as Float) - d[1]).abs() > 0.01) {
                    Application.Storage.setValue("lat", d[0].toFloat());
                    Application.Storage.setValue("lon", d[1].toFloat());
                }
                return loc;
            }
        }

        var lat = Application.Properties.getValue("Lat");     // manual settings
        var lon = Application.Properties.getValue("Lon");
        if (lat == null || lon == null || !validLatLon(lat as Float, lon as Float)) {
            lat = Application.Storage.getValue("lat");        // saved from last GPS fix
            lon = Application.Storage.getValue("lon");
        }
        if (lat != null && lon != null && validLatLon(lat as Float, lon as Float)) {
            return new Position.Location({:latitude => lat, :longitude => lon, :format => :degrees});
        }
        return null;
    }

    private function fmtHM(hour as Number, min as Number) as String {
        if (!System.getDeviceSettings().is24Hour) {
            hour = hour % 12;
            if (hour == 0) {
                hour = 12;
            }
        }
        return hour.format("%02d") + ":" + min.format("%02d");
    }

    // Weather under the time: icon + temperature (+ low / high), one row.
    private function drawWeatherBlock(dc as Dc, cx as Number, yc as Number, w as Number, h as Number) as Void {
        var s = n(10 * _sc);
        var left = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;
        var kind = 2;
        var t = "--";
        var range = "";
        var ok = false;

        if ((Toybox has :Weather) && (Weather has :getCurrentConditions)) {
            var c = Weather.getCurrentConditions();
            if (c != null) {
                ok = true;
                kind = classify(c.condition);
                if (c.temperature != null) {
                    t = c.temperature.toNumber().toString() + "°";
                }
                if ((c has :lowTemperature) && (c has :highTemperature)
                    && c.lowTemperature != null && c.highTemperature != null) {
                    range = c.lowTemperature.toNumber().toString() + "/"
                          + c.highTemperature.toNumber().toString() + "°";
                }
            }
        }

        var f1 = textFont(dc, t, (h * 0.075).toNumber(), (w * 0.26).toNumber(), "SunFont");
        var f2 = textFont(dc, range, (h * 0.052).toNumber(), (w * 0.26).toNumber(), "SunFont");
        var gap = n(8 * _sc);
        var w1 = dc.getTextWidthInPixels(t, f1);
        var w2 = (range.length() > 0) ? dc.getTextWidthInPixels(range, f2) : 0;
        var total = 2 * s + gap + w1 + ((w2 > 0) ? gap + w2 : 0);
        var x = cx - total / 2;

        drawWeatherIcon(dc, kind, x + s, yc, s, ok ? ICON_COLOR : ICON_DIM);
        dc.setColor(TEXT_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + 2 * s + gap, yc, f1, t, left);
        if (w2 > 0) {
            dc.setColor(GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(x + 2 * s + gap + w1 + gap, yc, f2, range, left);
        }
    }

    // Sunrise and sunset side by side, one row.
    private function drawSunTimes(dc as Dc, cx as Number, yc as Number, w as Number, h as Number) as Void {
        var s = n(9 * _sc);
        var left = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;
        var sr = "--:--";
        var ss = "--:--";
        var ok = false;

        var loc = getLocation();
        if (loc != null && (Toybox has :Weather) && (Weather has :getSunrise)) {
            var now = Time.now();
            var a = Weather.getSunrise(loc, now);
            var b = Weather.getSunset(loc, now);
            if (a != null) {
                var ia = Gregorian.info(a, Time.FORMAT_SHORT);
                sr = fmtHM(ia.hour, ia.min);
                ok = true;
            }
            if (b != null) {
                var ib = Gregorian.info(b, Time.FORMAT_SHORT);
                ss = fmtHM(ib.hour, ib.min);
            }
        }

        var f = textFont(dc, sr, (h * 0.064).toNumber(), (w * 0.26).toNumber(), "SunFont");
        var t1 = dc.getTextWidthInPixels(sr, f);
        var t2 = dc.getTextWidthInPixels(ss, f);
        var tgap = n(5 * _sc);
        var gap = n(20 * _sc);
        var total = (2 * s + tgap + t1) + gap + (2 * s + tgap + t2);
        var x = cx - total / 2;
        var col = ok ? ICON_COLOR : ICON_DIM;

        drawIcon(dc, 12, x + s, yc, s, col);
        dc.setColor(TEXT_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + 2 * s + tgap, yc, f, sr, left);
        x += 2 * s + tgap + t1 + gap;

        drawIcon(dc, 13, x + s, yc, s, col);
        dc.setColor(TEXT_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + 2 * s + tgap, yc, f, ss, left);
    }

    // =====================================================
    //  Data helpers
    // =====================================================

    private function ratio(v as Numeric or Null, g as Numeric or Null) as Float {
        if (v == null || g == null || g == 0) {
            return 0.0;
        }
        var r = v.toFloat() / g.toFloat();
        if (r < 0.0) { return 0.0; }
        return (r > 1.0) ? 1.0 : r;
    }

    private function compact(v as Numeric or Null) as String {
        if (v == null) {
            return "--";
        }
        if (v >= 10000) {
            return (v / 1000.0).format("%.1f") + "k";
        }
        return v.toNumber().toString();
    }

    private function getHeartRate() as Number or Null {
        var a = Activity.getActivityInfo();
        if (a != null && a.currentHeartRate != null) {
            return a.currentHeartRate;
        }
        var it = ActivityMonitor.getHeartRateHistory(1, true);
        var s = it.next();
        if (s != null && s.heartRate != ActivityMonitor.INVALID_HR_SAMPLE) {
            return s.heartRate;
        }
        return null;
    }

    private function getBodyBattery() as Number or Null {
        if ((Toybox has :SensorHistory) && (SensorHistory has :getBodyBatteryHistory)) {
            var it = SensorHistory.getBodyBatteryHistory({
                :period => new Time.Duration(3600),
                :order => SensorHistory.ORDER_NEWEST_FIRST
            });
            if (it != null) {
                var smp = it.next();
                var cnt = 0;
                while (smp != null && cnt < 30) {
                    if (smp.data != null) {
                        var v = smp.data.toNumber();
                        if (v != _bb) {
                            _bb = v;
                            Application.Storage.setValue("bb", v);
                        }
                        return _bb;
                    }
                    smp = it.next();
                    cnt++;
                }
            }
        }
        if (_bb == null) {                                // storage is empty: take last saved value
            var saved = Application.Storage.getValue("bb");
            if (saved instanceof Number) {
                _bb = saved as Number;
            }
        }
        return _bb;
    }

    private function getTemperature() as Number or Null {
        if ((Toybox has :Weather) && (Weather has :getCurrentConditions)) {
            var c = Weather.getCurrentConditions();
            if (c != null && c.temperature != null) {
                return c.temperature.toNumber();
            }
        }
        return null;
    }

    // =====================================================
    //  Vector icons (no bitmaps needed). Grid is -10..10 units, scaled by s/10.
    //  All icons are drawn in ONE colour (col): pastel grey, or dimmed when inactive.
    // =====================================================

    private function u(c as Number, v as Numeric, k as Float) as Number {
        return Math.round(c + v * k).toNumber();
    }

    private function sz(v as Numeric, k as Float) as Number {
        var r = (v * k).toNumber();
        return (r < 1) ? 1 : r;
    }

    private function ln(dc as Dc, x as Number, y as Number, k as Float,
                        a as Numeric, b as Numeric, c as Numeric, d as Numeric) as Void {
        dc.drawLine(u(x, a, k), u(y, b, k), u(x, c, k), u(y, d, k));
    }

    private function poly(dc as Dc, x as Number, y as Number, k as Float, p as Array) as Void {
        var pts = [];
        for (var i = 0; i < p.size(); i += 2) {
            pts.add([u(x, p[i], k), u(y, p[i + 1], k)]);
        }
        dc.fillPolygon(pts);
    }

    // Flame outline, points relative to the centre (height -7..7)
    private function flamePts() as Array {
        return [[0, -7], [1.4, -5.2], [2.6, -3.6], [3.6, -2.1], [4.4, -0.8],
            [4.8, 0.6], [5.0, 2.0], [4.6, 3.9], [3.5, 5.5], [1.9, 6.6], [0.0, 7.0],
            [-1.9, 6.6], [-3.5, 5.5], [-4.6, 3.9], [-5.0, 2.0], [-4.8, 0.4],
            [-4.2, -0.9], [-3.5, -2.1], [-2.7, -3.4], [-2.0, -5.0], [-1.5, -4.4],
            [-1.2, -4.1], [-0.8, -4.3], [-0.5, -5.2], [0.0, -7.0]];
    }
    

    // ids: 0 steps, 1 heart, 2 flame, 3 stairs, 4 pin, 5 stopwatch, 6 bolt, 7 thermometer,
    //      10 bell, 11 bluetooth, 12 sunrise, 13 sunset, 14 battery, 15 alarm
    private function drawIcon(dc as Dc, id as Number, x as Number, y as Number, s as Number, col as Number) as Void {
        var k = s / 10.0;
        var pw = (k * 2.0).toNumber();
        if (pw < 2) { pw = 2; }
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(pw);

        if (id == 0) {                                   // steps: two footprints (forefoot + heel)
            dc.fillEllipse(u(x, -5.7, k), u(y, 0, k), sz(2.9, k), sz(4.3, k));
            dc.fillEllipse(u(x, -5.7, k), u(y, 8.6, k), sz(2.9, k), sz(1.4, k));
            dc.fillEllipse(u(x, 4.3, k), u(y, -5.7, k), sz(2.9, k), sz(4.3, k));
            dc.fillEllipse(u(x, 4.3, k), u(y, 2.9, k), sz(2.9, k), sz(1.4, k));
        } else if (id == 1) {                            // heart
            dc.fillCircle(u(x, -4, k), u(y, -3, k), sz(4.5, k));
            dc.fillCircle(u(x, 4, k), u(y, -3, k), sz(4.5, k));
            poly(dc, x, y, k, [-8.2, -0.5, 8.2, 1, 1, 9.5]);
        } else if (id == 2) {                            // flame: outline
            var fp = flamePts();
            var fk = s / 7.0;
            for (var i = 1; i < fp.size(); i++) {
                var a = fp[i - 1] as Array;
                var b = fp[i] as Array;
                dc.drawLine(u(x, a[0], fk), u(y, a[1], fk), u(x, b[0], fk), u(y, b[1], fk));
            }
        } else if (id == 3) {                            // stairs
            ln(dc, x, y, k, -9, 8, -3, 8);
            ln(dc, x, y, k, -3, 8, -3, 2);
            ln(dc, x, y, k, -3, 2, 3, 2);
            ln(dc, x, y, k, 3, 2, 3, -4);
            ln(dc, x, y, k, 3, -4, 9, -4);
        } else if (id == 4) {                            // location pin
            dc.fillCircle(x, u(y, -3, k), sz(6, k));
            poly(dc, x, y, k, [-5, 0, 5, 0, 0, 10]);
            dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x, u(y, -3, k), sz(2.2, k));
        } else if (id == 5) {                            // stopwatch
            dc.drawCircle(x, u(y, 1, k), sz(8, k));
            ln(dc, x, y, k, 0, 1, 0, -4);
            ln(dc, x, y, k, 0, 1, 4, 3);
            ln(dc, x, y, k, -2.5, -9.5, 2.5, -9.5);
        } else if (id == 6) {                            // lightning bolt
            poly(dc, x, y, k, [2, -10, -6, 2, -1, 2, -3, 10, 6, -3, 1, -3]);
        } else if (id == 7) {                            // thermometer
            dc.fillRoundedRectangle(u(x, -2, k), u(y, -9, k), sz(4, k), sz(13, k), sz(2, k));
            dc.fillCircle(x, u(y, 6, k), sz(4.5, k));
        } else if (id == 10) {                           // bell (notifications)
            dc.drawArc(x, u(y, -3.1, k), sz(6.7, k), Graphics.ARC_COUNTER_CLOCKWISE, 0, 180);
            ln(dc, x, y, k, -6.7, -3.1, -8.9, 4.7);
            ln(dc, x, y, k, 6.7, -3.1, 8.9, 4.7);
            ln(dc, x, y, k, -8.9, 4.7, 8.9, 4.7);
            dc.fillCircle(x, u(y, 8, k), sz(2.2, k));
        } else if (id == 11) {                           // bluetooth
            ln(dc, x, y, k, -3.5, -6.5, 3.5, 3);
            ln(dc, x, y, k, 4.5, 3, 0, 8);
            ln(dc, x, y, k, 0, 8, 0, -8);
            ln(dc, x, y, k, 0, -8, 4.5, -3);
            ln(dc, x, y, k, 3.5, -3, -3.5, 6.5);
        } else if (id == 12 || id == 13) {               // sunrise / sunset
            dc.drawArc(x, u(y, 5, k), sz(6, k), Graphics.ARC_COUNTER_CLOCKWISE, 0, 180);
            ln(dc, x, y, k, -9, 5, 9, 5);
            ln(dc, x, y, k, 0, -9, 0, -3);
            if (id == 12) {
                ln(dc, x, y, k, -3, -6, 0, -9);
                ln(dc, x, y, k, 3, -6, 0, -9);
            } else {
                ln(dc, x, y, k, -3, -6, 0, -3);
                ln(dc, x, y, k, 3, -6, 0, -3);
            }
        } else if (id == 14) {                           // battery
            dc.drawRectangle(u(x, -9, k), u(y, -5, k), sz(16, k), sz(10, k));
            dc.fillRectangle(u(x, 7.5, k), u(y, -2, k), sz(2.5, k), sz(4, k));
            dc.fillRectangle(u(x, -7, k), u(y, -3, k), sz(10, k), sz(6, k));
        } else if (id == 15) {                           // alarm clock
            dc.drawCircle(x, u(y, 1, k), sz(7.8, k));
            ln(dc, x, y, k, 0, 1, 0, -3.3);
            ln(dc, x, y, k, 0, 1, 3.3, 3.3);
            ln(dc, x, y, k, -8.9, -6.7, -5.6, -10);
            ln(dc, x, y, k, 8.9, -6.7, 5.6, -10);
        }
        dc.setPenWidth(1);
    }

    // ---- weather glyphs (single colour): 0 sun, 1 partly cloudy, 2 cloud, 3 rain, 4 snow, 5 storm, 6 fog ----

    private function sunShape(dc as Dc, x as Number, y as Number, k as Float, col as Number) as Void {
        var d = [[1.0, 0.0], [0.7, 0.7], [0.0, 1.0], [-0.7, 0.7], [-1.0, 0.0], [-0.7, -0.7], [0.0, -1.0], [0.7, -0.7]];
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(sz(2.0, k));
        dc.fillCircle(x, y, sz(4, k));
        for (var i = 0; i < 8; i++) {
            dc.drawLine(u(x, d[i][0] * 6.5, k), u(y, d[i][1] * 6.5, k),
                        u(x, d[i][0] * 9.5, k), u(y, d[i][1] * 9.5, k));
        }
    }

    private function cloudShape(dc as Dc, x as Number, y as Number, k as Float, col as Number) as Void {
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(u(x, -4, k), u(y, 1, k), sz(4, k));
        dc.fillCircle(u(x, 1, k), u(y, -1, k), sz(5, k));
        dc.fillCircle(u(x, 6, k), u(y, 2, k), sz(3.5, k));
        dc.fillRectangle(u(x, -4, k), u(y, 1, k), sz(10, k), sz(4, k));
    }

    private function drawWeatherIcon(dc as Dc, kind as Number, x as Number, y as Number, s as Number,
                                     col as Number) as Void {
        var k = s / 10.0;
        dc.setPenWidth(sz(2.0, k));

        if (kind == 0) {
            sunShape(dc, x, y, k, col);
        } else if (kind == 1) {
            sunShape(dc, u(x, -3, k), u(y, -3, k), k * 0.75, col);
            cloudShape(dc, u(x, 2, k), u(y, 3, k), k * 0.85, col);
        } else if (kind == 2) {
            cloudShape(dc, x, y, k, col);
        } else if (kind == 3) {
            cloudShape(dc, x, u(y, -3, k), k, col);
            ln(dc, x, y, k, -3, 4, -4.5, 8);
            ln(dc, x, y, k, 1, 4, -0.5, 8);
            ln(dc, x, y, k, 5, 4, 3.5, 8);
        } else if (kind == 4) {
            cloudShape(dc, x, u(y, -3, k), k, col);
            dc.fillCircle(u(x, -3, k), u(y, 6, k), sz(1.4, k));
            dc.fillCircle(u(x, 1, k), u(y, 8, k), sz(1.4, k));
            dc.fillCircle(u(x, 5, k), u(y, 6, k), sz(1.4, k));
        } else if (kind == 5) {
            cloudShape(dc, x, u(y, -3, k), k, col);
            poly(dc, x, y, k, [1.5, 2, -3, 7, 0, 7, -1.5, 11, 4, 5, 1, 5]);
        } else {
            dc.setColor(col, Graphics.COLOR_TRANSPARENT);
            ln(dc, x, y, k, -8, -5, 8, -5);
            ln(dc, x, y, k, -5, 0, 9, 0);
            ln(dc, x, y, k, -8, 5, 6, 5);
        }
        dc.setPenWidth(1);
    }
}