# Accuracy comparisons

Astro's sunrise, sunset, moonrise, moonset, equinoxes, solstices and lunar phases were compared with [Skyfield](https://rhodesmill.org/skyfield/) 1.55, an independent Python implementation, with both libraries reading the same JPL `de440s.bsp` file, and with the minute-rounded times published by the US Naval Observatory (USNO) and [timeanddate.com](https://www.timeanddate.com/astronomy/) that Astro's test suite carries. The [accuracy guide](accuracy.md) covers the analytical series used outside the ephemeris, ΔT, and eclipses.

## Summary

* **Against Skyfield** — from 1950 to 2050, sunrise and sunset agree to within 1.6 seconds below 60° of latitude, and moonrise and moonset to within 1.1 seconds below 60° and 2.2 seconds above it. From 1901 to 2099, equinoxes and solstices agree to within 1.1 seconds of Terrestrial Time, and new and full moons to within 0.12 seconds.

* **Against USNO and timeanddate.com** — every result is within the one-minute rounding of the published time, apart from three sunsets 60.6 seconds away, which is that rounding meeting a sub-second difference.

* **Against the sky** — all of these compute the same standard model of the horizon, so they agree with each other far more closely than any of them agrees with an observation; see [Sources of the remaining differences](#sources-of-the-remaining-differences).

## Sunrise and sunset

### Against Skyfield

Every 7th day of 1950, 1985, 2000, 2025, 2050 and 2090, at twelve places: Sydney, Moscow, New York, São Paulo, Beijing, London, Tokyo, Singapore and Nairobi below 60° of latitude, and Reykjavík (64.1° N), Tromsø (69.6° N) and Ushuaia (54.8° S, grouped with them for its long grazing twilights). Times are compared in UT1. Neither library found a rising or setting the other did not.

| Event | Places | Cases | Max | Mean |
|---|---|---|---|---|
| Sunrise, 1950–2050 | below 60° | 2,340 | 1.50 s | 0.81 s |
| Sunset, 1950–2050 | below 60° | 2,340 | 1.53 s | 0.83 s |
| Sunrise, 1950–2050 | high latitudes | 696 | 18.4 s | 1.94 s |
| Sunset, 1950–2050 | high latitudes | 698 | 18.4 s | 1.97 s |

The difference is the size of the Sun. Astro takes the conventional semi-diameter of 16′, as USNO does; Skyfield uses the Sun's apparent semi-diameter, which varies between 15.7′ and 16.3′ over the year. Sunrise is earlier and sunset later in Skyfield by the same amount, and where the Sun crosses the horizon at a shallow angle, as at Tromsø, the same fraction of an arcminute takes longer to cross. In 2090 the differences are much the same, 1.74 s at most below 60°.

### Against timeanddate.com

Every day of December 2019 in Sydney, Moscow, New York, São Paulo and Beijing, 310 times published to the minute.

| Comparison | Max | Mean | Within 60 s |
|---|---|---|---|
| Astro against timeanddate.com | 60.6 s | 28.8 s | 307/310 |

## Moonrise and moonset

### Against Skyfield

The same days and places as for the Sun, in UT1.

| Event | Places | Cases | Max | Mean |
|---|---|---|---|---|
| Moonrise, 1950–2050 | below 60° | 2,263 | 0.87 s | 0.13 s |
| Moonset, 1950–2050 | below 60° | 2,264 | 1.09 s | 0.14 s |
| Moonrise, 1950–2050 | high latitudes | 642 | 2.1 s | 0.16 s |
| Moonset, 1950–2050 | high latitudes | 644 | 2.2 s | 0.17 s |

The differences grow with the difference between the two libraries' predictions of ΔT, because the Moon's position is computed in Terrestrial Time and moves about half an arcsecond a second. Up to 2025 both use observed values; Astro's ΔT is 17 s larger than Skyfield's in 2050 and 84 s larger in 2090, where moonrise and moonset differ by 3.2 s on average and 6.9 s at most. Neither prediction can be checked until then.

### Against USNO

The 67 moonrises and moonsets of March 2026 in New York, London, Sydney and Tokyo in the test suite, from the USNO Astronomical Applications API, published to the minute.

| Comparison | Max | Mean | Within 60 s |
|---|---|---|---|
| Astro against USNO | 29.2 s | 15.5 s | 67/67 |

A mean of 15 seconds and a maximum of 30 seconds is what rounding to the nearest minute produces on its own, so this comparison shows agreement to within USNO's published precision and nothing finer.

## Equinoxes and solstices

### Against Skyfield

All 796 equinoxes and solstices from 1901 to 2099, from Skyfield's `almanac.seasons`, compared in Terrestrial Time (TT) so that ΔT plays no part.

| Span | Cases | Max | Mean |
|---|---|---|---|
| 1901–2099 | 796 | 1.11 s | 0.26 s |
| 1972–2025 | 216 | 0.89 s | 0.22 s |
| 2026–2099 | 296 | 1.11 s | 0.31 s |

The remaining difference comes from nutation: Astro uses the largest 17 terms of the IAU 1980 series, which differ from Skyfield's IAU 2000B by up to 22 milliarcseconds, about half a second of the Sun's motion. Both use the IAU 2006 precession; with the IAU 1976 precession that Astro used before, whose rate is 0.3″ a century too fast, the differences reached 7.8 s at the ends of the range.

### Against published times

The 42 June and December solstices from 2000 to 2020 in the test suite, published to the minute in UTC.

| Comparison | Max | Mean | Within 60 s |
|---|---|---|---|
| Astro against published solstices | 30.2 s | 15.2 s | 42/42 |

## New and full moons

### Against Skyfield

Every new and full moon from 1950 to 2095, from Skyfield's `almanac.moon_phases`, compared in TT. A phase is a difference of two longitudes, so it does not depend on the precession.

| Phase | Cases | Max | Mean |
|---|---|---|---|
| New moon | 1,806 | 0.12 s | 0.06 s |
| Full moon | 1,806 | 0.12 s | 0.06 s |

### Against published times

The 49 phases of 2021 in the test suite, published to the minute in UTC.

| Comparison | Max | Mean | Within 60 s |
|---|---|---|---|
| Astro against published phases | 32.8 s | 15.9 s | 49/49 |

## Sources of the remaining differences

* **The horizon model** — a rise or set is computed for a standard refraction of 34′ and, for the Sun, a semi-diameter of 16′. The refraction of the real atmosphere at the horizon varies by several arcminutes with temperature and pressure, which moves an observed sunrise by tens of seconds at mid-latitudes and by minutes near the poles. No published sunrise, Astro's included, is accurate to the second against the sky.

* **ΔT** — Astro uses observed values of ΔT (TT − UT) from 1972 to 2025, and after that a curve that joins the long-term tidal parabola of Morrison and Stephenson by 2150. An error in ΔT moves a rise, a set, an equinox or a phase in UTC by the same number of seconds. Other predictions, such as Skyfield's, which grows more slowly from today's value, already differ from Astro's by 17 s in 2050 and 84 s in 2090, and the true value cannot be known in advance.

* **UTC and UT1** — Astro treats UTC as UT1, which differ by up to 0.9 seconds, so a time in UTC can differ by that much from one computed with the observed difference.

* **Before 1972** — Skyfield expresses times before 1972 in a UTC defined as TAI − 10 s, where Astro gives Universal Time, so times before 1972 are compared in UT1 or TT here.
