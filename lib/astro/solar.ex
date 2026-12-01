defmodule Astro.Solar do
  @moduledoc """
  Solar position, orbital mechanics, and equinox/solstice calculations.

  ## Two sources of the Sun's position

  The Sun's apparent position comes from one of two sources:

  * **The JPL DE440s ephemeris**, read by `Astro.Ephemeris`. It is a
    numerical integration of the solar system, accurate to well under
    a milliarcsecond, but it covers a limited span of years (1900–2100
    for the file bundled with Astro).

  * **Analytical series**, computed in this module. They describe the
    Earth's orbit with a mean motion, the equation of the centre and a
    sum of periodic perturbations. They are less accurate (about 1″
    near the present) but give a position for any date.

  The [accuracy guide](accuracy.md) compares the two.

  The analytical series work from the Earth's orbital elements:
  `sun_geometric_mean_longitude/1`, `sun_geometric_mean_anomaly/1`,
  `earth_orbit_eccentricity/1` and `sun_equation_of_center/1`.

  For sunrise and sunset calculations see `Astro.Solar.SunRiseSet`.

  ## Function groups

  ### Position

  * `solar_position/1` — right ascension, declination and distance
  * `solar_ecliptic_longitude/1` — apparent ecliptic longitude at a moment
  * `solar_ecliptic_longitude_after/2`, `estimate_prior_solar_ecliptic_longitude/2`

  ### Analytical series

  * `analytical_solar_ecliptic_position/1` — apparent ecliptic longitude, latitude and distance
  * `analytical_solar_position/1` — apparent right ascension, declination and distance

  ### Orbital elements

  * `sun_geometric_mean_longitude/1`, `sun_geometric_mean_anomaly/1`
  * `earth_orbit_eccentricity/1`, `sun_equation_of_center/1`

  ### Time

  * `equation_of_time/1` — difference between apparent and mean solar time
  * `solar_noon/2` — the moment the Sun crosses a meridian
  * `solar_noon_utc/2` — the same, as minutes since midnight UTC

  ### Equinoxes and solstices

  * `equinox_and_solstice/2` — the moment the Sun's longitude reaches 0°, 90°, 180° or 270°

  ### Solar elevation

  * `solar_elevation/1` — zenith angle for geometric, civil, nautical,
    astronomical twilight or a custom elevation

  ## Time conventions

  Functions in this module accept either a **moment** (fractional days
  since epoch) or **Julian centuries** from J2000.0, as noted in each
  function's documentation. Use `Astro.Time.julian_centuries_from_moment/1`
  to convert between the two.

  """

  alias Astro.{Earth, Math, Time}

  import Time,
    only: [
      minutes_per_day: 0
    ]

  import Math,
    only: [
      deg: 1,
      mod: 2,
      to_degrees: 1
    ]

  @minutes_per_degree 4.0

  # Annual aberration constant in degrees (20.4898″ at 1 AU).
  @aberration_constant 20.4898 / 3600.0

  # The constant of aberration as it enters the equation of time, in
  # degrees (Meeus, Astronomical Algorithms, chapter 28).
  @equation_of_time_aberration 0.0057183

  # Periodic terms of the Sun's longitude (Bretagnon and Simon, as given in
  # Calendrical Calculations). Each row: coefficient, addend in degrees,
  # multiplier in degrees per Julian century.
  @sun_longitude_terms """
                       403406  270.54861      0.9287892
                       195207  340.19128  35999.1376958
                       119433   63.91854  35999.4089666
                       112392  331.26220  35998.7287385
                         3891  317.843    71998.20261
                         2819   86.631    71998.4403
                         1721  240.052    36000.35726
                          660  310.26     71997.4812
                          350  247.23     32964.4678
                          334  260.87       -19.4410
                          314  297.82    445267.1117
                          268  343.14     45036.8840
                          242  166.79         3.1008
                          234   81.53     22518.4434
                          158    3.50       -19.9739
                          132  132.75     65928.9345
                          129  182.95      9038.0293
                          114  162.03      3034.7684
                           99   29.8      33718.148
                           93  266.4       3034.448
                           86  249.2      -2280.773
                           78  157.6      29929.992
                           72  257.8      31556.493
                           68  185.1        149.588
                           64   69.9       9037.750
                           46    8.0     107997.405
                           38  197.1      -4444.176
                           37  250.4        151.771
                           32   65.3      67555.316
                           29  162.7      31556.080
                           28  341.5      -4561.540
                           27  291.6     107996.706
                           27   98.5       1221.655
                           25  146.7      62894.167
                           24  110.0      31437.369
                           21    5.2      14578.298
                           21  342.6     -31931.757
                           20  230.9      34777.243
                           18  256.1       1221.999
                           17   45.3      62894.511
                           14  242.9      -4442.039
                           13  115.2     107997.909
                           13  151.8        119.066
                           13  285.3      16859.071
                           12   53.3         -4.578
                           10  126.6      26895.292
                           10  205.7        -39.127
                           10   85.9      12297.536
                           10  146.1      90073.778
                       """
                       |> String.split("\n", trim: true)
                       |> Enum.map(fn line ->
                         [coefficient, addend, multiplier] =
                           line
                           |> String.split()
                           |> Enum.map(fn field ->
                             {value, ""} = Float.parse(field)
                             value
                           end)

                         {coefficient, addend, multiplier}
                       end)

  # The Sun's apparent longitude at each equinox and solstice, and the month
  # it falls in. A search starts a few weeks before the 1st of that month:
  # the Gregorian calendar keeps the events within a few days of their
  # present dates for ±10,000 years.
  @equinox_and_solstice %{
    march: {0.0, 3},
    june: {90.0, 6},
    september: {180.0, 9},
    december: {270.0, 12}
  }

  @days_before_search 20

  # A search for a solar longitude ends when its bracket is under a
  # millisecond. A float moment resolves 4e-9 days 50,000 years from 2000.
  @longitude_search_tolerance_days 1.0e-8

  # The Sun's apparent longitude advances by between 0.953° and 1.019° a
  # day today, and between 0.9475° and 1.0257° over 50,000 years either
  # side of J2000 as the orbit changes; these bounds are wider still. The
  # day searches estimate a crossing at the mean rate, look this many days
  # either side of the estimate, and narrow the window this many times
  # before searching for the crossing's moment.
  @slowest_solar_rate 0.90
  @fastest_solar_rate 1.08
  @days_per_degree 365.242189 / 360
  @days_around_estimate 5
  @crossing_day_steps 4

  # Equinoxes and solstices are found within this many years of 2000, the
  # range of the new moon searches. Far beyond it ΔT, the series and the
  # precision of a float moment all fail.
  @equinox_and_solstice_range_years 50_000

  # Solar noon is refined until a step is under a millisecond.
  @meridian_transit_tolerance_days 1.0e-8
  @meridian_transit_steps 8

  @solar_elevation %{
    geometric: 90.0,
    civil: 96.0,
    nautical: 102.0,
    astronomical: 108.0
  }

  @valid_solar_elevation Map.keys(@solar_elevation)

  @doc false
  def solar_position(t) do
    t
    |> apparent_sun_position()
    |> right_ascension_in_range()
  end

  @doc false
  # As `solar_position/1`, with the nutation at or near `t` already found, so
  # that a search can find it once for the span it samples. It applies to the
  # JPL position; the series, used outside the ephemeris, find their own.
  def solar_position(t, nutation) do
    t
    |> apparent_sun_position(nutation)
    |> right_ascension_in_range()
  end

  defp right_ascension_in_range({right_ascension, declination, distance}) do
    # Callers expect right ascension in (-180, 180], the range of the
    # previous atan2-based result, so it can occupy a Geo.PointZ longitude.
    right_ascension =
      if right_ascension > 180.0, do: right_ascension - 360.0, else: right_ascension

    {right_ascension, declination, distance}
  end

  # ── Choosing the source ───────────────────────────────────────────────────────
  #
  # The Sun's apparent position comes from the JPL ephemeris where the loaded
  # kernel covers the moment, and from the analytical series everywhere
  # else. Every position in this module goes through these two functions,
  # so the choice is made in one place. Distances are in astronomical units.

  defp apparent_sun_position(t) do
    t
    |> Astro.Ephemeris.sun_position_from_moment()
    |> sun_position_or_series(t)
  end

  defp apparent_sun_position(t, nutation) do
    t
    |> Astro.Ephemeris.sun_position_from_moment(nutation)
    |> sun_position_or_series(t)
  end

  defp sun_position_or_series({:ok, {right_ascension, declination, distance_km}}, _t) do
    {right_ascension, declination, Math.km_to_au(distance_km)}
  end

  defp sun_position_or_series({:error, :not_found}, t) do
    analytical_solar_position(t)
  end

  defp apparent_sun_ecliptic_position(t) do
    case Astro.Ephemeris.sun_ecliptic_position(t) do
      {:ok, {longitude, latitude, distance_km}} ->
        {longitude, latitude, Math.km_to_au(distance_km)}

      {:error, :not_found} ->
        analytical_solar_ecliptic_position(t)
    end
  end

  @doc false
  def solar_elevation(solar_elevation) when solar_elevation in @valid_solar_elevation do
    Map.get(@solar_elevation, solar_elevation)
  end

  def solar_elevation(solar_elevation) when is_number(solar_elevation) do
    solar_elevation
  end

  @doc """
  Returns the solar ecliptic longitude in degrees.

  ### Arguments

  * `t` is any moment in time expressed as a moment
    (fractional days since the epoch).

  ### Returns

  * the solar ecliptic longitude in degrees as a `float`,
    in the range 0..360.

  ### Notes

  The solar ecliptic longitude is the position of the Sun on the
  celestial sphere along the ecliptic. It is also an effective
  measure of the position of the Earth in its orbit around the Sun,
  taken as 0° at the moment of the vernal equinox.

  Since it is based on how far the Earth has moved in its orbit
  since the equinox, it is a measure of what time of the tropical
  year (the year of seasons) has elapsed, without the inaccuracies
  of a calendar date which is perturbed by leap years and calendar
  imperfections.

  The longitude comes from the JPL ephemeris where the loaded kernel
  covers `t`, and from `analytical_solar_ecliptic_position/1`, accurate
  to about 1″ near the present, everywhere else. Calendars that count
  months by the Sun's longitude, such as the Chinese and Japanese
  lunisolar calendars, find their solar terms for dates of any era this
  way.

  ### Accuracy

  From JPL inside the loaded ephemeris; elsewhere from
  `analytical_solar_ecliptic_position/1`, within 0.76″ RMS and about
  2.6″ of JPL over 1900–2100. The [accuracy guide](accuracy.md) gives
  the details.

  ### Examples

      iex> moment = Astro.Time.date_time_to_moment(~D[2024-03-20])
      iex> Astro.Solar.solar_ecliptic_longitude(moment)
      359.8713915976484

      iex> moment = Astro.Time.date_time_to_moment(~D[1000-06-01])
      iex> Astro.Solar.solar_ecliptic_longitude(moment) |> Float.round(4)
      69.5899

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 25 (solar coordinates).

  """
  def solar_ecliptic_longitude(t) do
    {longitude, _latitude, _distance} = apparent_sun_ecliptic_position(t)
    longitude
  end

  @doc """
  Returns the moment (UT) of the first time at or after moment `t`
  when the solar ecliptic longitude will be `lambda` degrees.

  ### Arguments

  * `lambda` is the target solar ecliptic longitude in degrees.

  * `t` is any moment in time expressed as a moment
    (fractional days since the epoch).

  ### Returns

  * the moment (fractional days since the epoch) when
    the solar ecliptic longitude reaches `lambda` degrees.

  ### Accuracy

  The search ends within a millisecond of the crossing, so the moment
  is as accurate as the longitude: the Sun moves about 2.5″ a minute,
  so 1″ of longitude is about 24 s.

  ### Examples

      # Find the June solstice (longitude 90°) in 2024
      iex> moment = Astro.Time.date_time_to_moment(~D[2024-05-22])
      iex> result = Astro.Solar.solar_ecliptic_longitude_after(90, moment)
      iex> {:ok, dt} = Astro.Time.date_time_from_moment(result)
      iex> dt.year
      2024
      iex> dt.month
      6

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 27 (equinoxes and solstices).

  """
  @spec solar_ecliptic_longitude_after(number(), Time.time()) :: Time.time()

  def solar_ecliptic_longitude_after(lambda, t) do
    rate = Time.mean_tropical_year() / deg(360)
    tau = t + rate * mod(lambda - solar_ecliptic_longitude(t), 360)
    a = max(t, tau - 5)
    b = tau + 5

    Math.invert_angular(
      &solar_ecliptic_longitude/1,
      lambda,
      a,
      b,
      @longitude_search_tolerance_days
    )
  end

  @doc """
  Returns an approximate moment at or before `t`
  when the solar ecliptic longitude just exceeded `lambda` degrees.

  ### Arguments

  * `lambda` is the target solar ecliptic longitude in degrees.

  * `t` is any moment in time expressed as a moment
    (fractional days since the epoch).

  ### Returns

  * the approximate moment (fractional days since the epoch)
    at or before `t` when the solar ecliptic longitude
    last exceeded `lambda` degrees.

  ### Examples

      # Estimate when the Sun last passed 90° before the June solstice
      iex> moment = Astro.Time.date_time_to_moment(~D[2024-06-21])
      iex> result = Astro.Solar.estimate_prior_solar_ecliptic_longitude(90, moment)
      iex> {:ok, dt} = Astro.Time.date_time_from_moment(result)
      iex> dt.year
      2024
      iex> dt.month
      6

  ### Reference

  * Edward M. Reingold and Nachum Dershowitz, *Calendrical
    Calculations*, `estimate-prior-solar-longitude`.

  """
  def estimate_prior_solar_ecliptic_longitude(lambda, t) do
    rate = Time.mean_tropical_year() / deg(360)
    tau = t - rate * mod(solar_ecliptic_longitude(t) - lambda, 360)
    cap_delta = mod(solar_ecliptic_longitude(tau) - lambda + deg(180), 360) - deg(180)
    min(t, tau - rate * cap_delta)
  end

  @doc """
  Returns the local day on which the Sun's apparent longitude first
  reaches `lambda` at or after the start of a local day.

  Calendars that follow the Sun, such as the Chinese solar terms, need
  only the day on which its longitude reaches a value, in the time they
  keep. This is that day, at the offset in force when the longitude is
  reached: the same day as `solar_ecliptic_longitude_after/2` from
  local midnight, read at the local date, found faster.

  The Sun's longitude always advances, at between 0.95° and 1.03° a
  day, so one longitude evaluated near the crossing places it within a
  narrow window. The search narrows the window until it falls on one
  local day, and only a crossing near local midnight is found to its
  moment.

  ### Arguments

  * `lambda` is the apparent ecliptic longitude in degrees.

  * `day` is a local day as an integer number of days since
    `0000-01-01`.

  * `offset` is the local time's offset from UTC in days, as a number,
    or a 1-arity function that returns the offset for a moment.

  ### Returns

  * the local day as an integer number of days since `0000-01-01`.

  ### Accuracy

  The same day as the moment search; see
  `solar_ecliptic_longitude_after/2`.

  ### Examples

      iex> day = Date.to_gregorian_days(~D[2024-01-01])
      iex> Astro.Solar.solar_longitude_day_on_or_after(315, day, 8 / 24) |> Date.from_gregorian_days()
      ~D[2024-02-04]

  ### Reference

  * Edward M. Reingold and Nachum Dershowitz, *Calendrical
    Calculations*, `solar-longitude-after`.

  """
  @doc since: "2.10.0"
  @spec solar_longitude_day_on_or_after(
          number(),
          integer(),
          number() | (Time.moment() -> number())
        ) :: integer()

  def solar_longitude_day_on_or_after(lambda, day, offset) when is_integer(day) do
    start = day - offset_at(offset, day)
    estimate = start + @days_per_degree * mod(lambda - solar_ecliptic_longitude(start), 360)
    bounds = {max(start, estimate - @days_around_estimate), estimate + @days_around_estimate}

    crossing_day(lambda, estimate, bounds, offset, @crossing_day_steps)
  end

  @doc """
  Returns the local day on which the Sun's apparent longitude last
  reached `lambda`, on or before a local day.

  This is the day, at the offset in force when the longitude is
  reached, of the last time it reached `lambda` before the end of
  `day`. With `lambda` 270 it is the day of the December solstice on
  or before `day`, which the Chinese calendar counts its years from.
  See `solar_longitude_day_on_or_after/3` for how it is found.

  ### Arguments

  * `lambda` is the apparent ecliptic longitude in degrees.

  * `day` is a local day as an integer number of days since
    `0000-01-01`.

  * `offset` is the local time's offset from UTC in days, as a number,
    or a 1-arity function that returns the offset for a moment.

  ### Returns

  * the local day as an integer number of days since `0000-01-01`.

  ### Accuracy

  The day of the crossing found to within a millisecond, as
  `solar_ecliptic_longitude_after/2` finds it.

  ### Examples

      iex> day = Date.to_gregorian_days(~D[2025-03-01])
      iex> Astro.Solar.solar_longitude_day_on_or_before(270, day, 8 / 24) |> Date.from_gregorian_days()
      ~D[2024-12-21]

  ### Reference

  * Edward M. Reingold and Nachum Dershowitz, *Calendrical
    Calculations*, `estimate-prior-solar-longitude` and the winter
    solstice of the Chinese calendar.

  """
  @doc since: "2.10.0"
  @spec solar_longitude_day_on_or_before(
          number(),
          integer(),
          number() | (Time.moment() -> number())
        ) :: integer()

  def solar_longitude_day_on_or_before(lambda, day, offset) when is_integer(day) do
    finish = day + 1 - offset_at(offset, day + 1)
    estimate = finish - @days_per_degree * mod(solar_ecliptic_longitude(finish) - lambda, 360)
    bounds = {estimate - @days_around_estimate, min(finish, estimate + @days_around_estimate)}

    crossing_day(lambda, estimate, bounds, offset, @crossing_day_steps)
  end

  # The local day of the crossing of `lambda` within `bounds`. Each step
  # evaluates the longitude at `guess` and bounds the crossing between the
  # slowest and fastest rates of the Sun's motion; when that window is on
  # one local day it is the answer, and otherwise the guess moves to the
  # crossing at the mean rate. If the steps run out the crossing is found
  # to its moment.
  defp crossing_day(lambda, _guess, {first, last}, offset, 0) do
    crossing =
      Math.invert_angular(
        &solar_ecliptic_longitude/1,
        lambda,
        first,
        last,
        @longitude_search_tolerance_days
      )

    floor(crossing + offset_at(offset, crossing))
  end

  defp crossing_day(lambda, guess, {first, last} = bounds, offset, steps) do
    degrees = mod(lambda - solar_ecliptic_longitude(guess) + 180.0, 360.0) - 180.0

    earliest =
      max(first, guess + min(degrees / @slowest_solar_rate, degrees / @fastest_solar_rate))

    latest = min(last, guess + max(degrees / @slowest_solar_rate, degrees / @fastest_solar_rate))
    earliest_offset = offset_at(offset, earliest)

    if earliest_offset == offset_at(offset, latest) and
         floor(earliest + earliest_offset) == floor(latest + earliest_offset) do
      floor(earliest + earliest_offset)
    else
      crossing_day(lambda, guess + degrees * @days_per_degree, bounds, offset, steps - 1)
    end
  end

  defp offset_at(offset, _moment) when is_number(offset) do
    offset
  end

  defp offset_at(offset, moment) when is_function(offset, 1) do
    offset.(moment)
  end

  @doc """
  Returns the moment of solar noon on a day at a longitude.

  Solar noon is the moment the Sun crosses a location's meridian,
  when its local hour angle (the local apparent sidereal time less
  the Sun's apparent right ascension) is zero. The search starts at
  12:00 local mean time, `longitude / 360` of a day before 12:00 UT,
  which is within about 16 minutes of the answer (the equation of
  time, `equation_of_time/1`). Each step then moves the moment by the
  hour angle divided by the 360° a day at which it grows, until the
  step is under a millisecond; three steps are usually enough.

  ### Arguments

  * `t` is the moment of 0h UT on the day of solar noon.

  * `longitude` is the longitude in degrees of the location from
    which solar noon is to be measured. West is negative.

  ### Returns

  * the moment of solar noon.

  ### Accuracy

  The hour angle is solved to a millisecond, so solar noon is as
  accurate as the Sun's right ascension and the sidereal time; see
  `Astro.solar_noon/2`.

  ### Examples

      iex> midnight = Astro.Time.date_time_to_moment(~D[2019-12-06])
      iex> noon = Astro.Solar.solar_noon(midnight, 151.20666584)
      iex> {:ok, date_time} = Astro.Time.date_time_from_moment(noon)
      iex> DateTime.truncate(date_time, :second)
      ~U[2019-12-06 01:45:52Z]

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 15 (rising, transit and setting).

  """
  @doc since: "2.10.0"
  @spec solar_noon(Time.moment(), Astro.longitude()) :: Time.moment()
  def solar_noon(t, longitude) do
    mean_noon = t + 0.5 - longitude / 360.0
    meridian_transit(mean_noon, longitude, @meridian_transit_steps)
  end

  # Newton's method on the Sun's local hour angle, which grows by about 360°
  # a day. Stops when a step is under the tolerance or the steps run out.
  defp meridian_transit(moment, longitude, steps_left) do
    correction = local_hour_angle(moment, longitude) / 360.0
    transit = moment - correction

    if abs(correction) < @meridian_transit_tolerance_days or steps_left <= 1 do
      transit
    else
      meridian_transit(transit, longitude, steps_left - 1)
    end
  end

  # The Sun's local hour angle in degrees, from −180° to 180°: negative
  # before the Sun crosses the meridian and positive after.
  defp local_hour_angle(moment, longitude) do
    {right_ascension, _declination, _distance} = apparent_sun_position(moment)
    local_sidereal_time = Time.apparent_sidereal_from_moment(moment) + longitude

    mod(local_sidereal_time - right_ascension + 180.0, 360.0) - 180.0
  end

  @doc """
  Returns solar noon as minutes since midnight UTC.

  This is `solar_noon/2` measured in minutes from the start of the
  day.

  ### Arguments

  * `julian_centuries` is 0h UT on the day of solar noon, as
    Julian centuries from J2000.0 (for example, from
    `Astro.Time.julian_day_from_date/1` and
    `Astro.Time.julian_centuries_from_julian_day/1`).

  * `longitude` is the longitude in degrees of the
    location from which solar noon is to be measured.
    West is negative.

  ### Returns

  * solar noon as a `float` number of minutes since
    midnight UTC.

  ### Accuracy

  As for `solar_noon/2`.

  ### Examples

      iex> julian_day = Astro.Time.julian_day_from_date(~D[2000-01-01])
      iex> julian_centuries = Astro.Time.julian_centuries_from_julian_day(julian_day)
      iex> Astro.Solar.solar_noon_utc(julian_centuries, 151.2093) |> Float.round(2)
      118.25

  """
  @spec solar_noon_utc(float, Astro.longitude()) :: float()
  def solar_noon_utc(julian_centuries, longitude) do
    midnight = Time.j2000() + julian_centuries * Time.julian_days_per_century()
    noon = solar_noon(midnight, longitude)

    (noon - midnight) * minutes_per_day()
  end

  @doc """
  Returns the equation of time in minutes.

  ### Arguments

  * `julian_centuries` is any moment in time expressed
    as Julian centuries from J2000.0.

  ### Returns

  * the discrepancy between apparent solar time and
    mean solar time in minutes as a `float`. A positive
    value means the sundial is ahead of the clock.

  ### Notes

  The equation of time describes the discrepancy between
  apparent solar time (which directly tracks the Sun's
  diurnal motion) and mean solar time (which tracks a
  theoretical mean Sun with uniform motion).

  During a year the equation of time ranges from about
  +16 min 33 s (around 3 November) to −14 min 6 s
  (around 11 February), with zeros near 15 April,
  13 June, 1 September, and 25 December.

  The two principal causes are the obliquity of the
  ecliptic (~23.44°) and the eccentricity of the
  Earth's orbit (~0.0167).

  It is calculated as in Meeus, *Astronomical Algorithms*,
  chapter 28: the Sun's mean longitude, less the constant of
  aberration (0.0057183°), less the Sun's apparent right
  ascension, plus the nutation in right ascension (Δψ cos ε),
  converted to minutes at four minutes of time a degree.

  ### Accuracy

  Solar noon taken as 12:00 local mean time less this equation of
  time agrees with the meridian transit to 0.2 s over 1850–2149. Far
  from the present the mean Sun, in dynamical time, and the Earth's
  rotation drift apart by ΔT, and the agreement falls to about 3 s at
  the year 1000, which is why `solar_noon/2` solves for the transit
  instead.

  ### Examples

      iex> Astro.Solar.equation_of_time(0.0) |> Float.round(4)
      -3.2815

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 28 (equation of time).

  * [Equation of time](https://en.wikipedia.org/wiki/Equation_of_time),
    Wikipedia.

  """
  @spec equation_of_time(float) :: float()
  def equation_of_time(julian_centuries) when is_float(julian_centuries) do
    moment = Time.moment_from_julian_centuries(julian_centuries)
    {right_ascension, _declination, _distance} = apparent_sun_position(moment)
    {delta_psi, delta_epsilon, mean_obliquity} = Earth.nutation(julian_centuries)

    nutation_in_right_ascension =
      to_degrees(delta_psi) * :math.cos(mean_obliquity + delta_epsilon)

    equation =
      mean_longitude_of_date(julian_centuries) - @equation_of_time_aberration - right_ascension +
        nutation_in_right_ascension

    degrees = mod(equation + 180.0, 360.0) - 180.0
    degrees * @minutes_per_degree
  end

  # The Sun's mean longitude referred to the mean equinox of date, from
  # VSOP87 (Meeus, Astronomical Algorithms, equation 28.2). Its argument is
  # Julian millennia of dynamical time from J2000.0.
  defp mean_longitude_of_date(julian_centuries) do
    julian_millennia = julian_centuries / 10.0

    Math.poly(julian_millennia, [
      280.4664567,
      360_007.6982779,
      0.03032028,
      1 / 49_931,
      -1 / 15_300,
      -1 / 2_000_000
    ])
  end

  @doc """
  Returns the Sun's geometric mean longitude in degrees.

  ### Arguments

  * `julian_centuries` is any moment in time expressed
    as Julian centuries from J2000.0.

  ### Returns

  * the mean solar longitude in degrees as a `float`,
    in the range 0..360.

  ### Notes

  Mean longitude is a convenient uniform measure of how
  far around its orbit a body has progressed since passing
  the reference direction. While mean longitude assumes
  constant speed, true longitude accounts for the body's
  actual speed which varies around its elliptical orbit.
  The difference between the two is the equation of the
  centre.

  ### Accuracy

  This is a mean element, not a position. Combined as in Meeus,
  *Astronomical Algorithms*, chapter 25 (the Sun's true longitude is
  the mean longitude plus the equation of the centre, then corrected
  for aberration and nutation), the elements give the Sun's apparent
  longitude to 0.003° RMS and 0.009° at most against JPL over
  1900–2100, the 0.01° Meeus states for the method.

  ### Examples

      iex> Astro.Solar.sun_geometric_mean_longitude(0.0)
      280.46646

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 25 (solar coordinates).

  * [Mean longitude](https://en.wikipedia.org/wiki/Mean_longitude),
    Wikipedia.

  """
  @spec sun_geometric_mean_longitude(float) :: float()
  def sun_geometric_mean_longitude(julian_centuries) do
    longitude = 280.46646 + julian_centuries * (36_000.76983 + 0.0003032 * julian_centuries)
    Math.mod(longitude, 360.0)
  end

  @doc """
  Returns the Sun's geometric mean anomaly in degrees.

  ### Arguments

  * `julian_centuries` is any moment in time expressed
    as Julian centuries from J2000.0.

  ### Returns

  * the mean anomaly in degrees as a `float`,
    in the range 0..360.

  ### Notes

  The mean anomaly is the angle the Earth would have moved through
  since perihelion if it travelled its orbit at a constant speed
  (Meeus, *Astronomical Algorithms*, equation 25.3). It grows
  uniformly with time, which makes it the natural argument for the
  equation of the centre.

  ### Accuracy

  This is a mean element, not a position. Combined as in Meeus,
  *Astronomical Algorithms*, chapter 25 (the Sun's true longitude is
  the mean longitude plus the equation of the centre, then corrected
  for aberration and nutation), the elements give the Sun's apparent
  longitude to 0.003° RMS and 0.009° at most against JPL over
  1900–2100, the 0.01° Meeus states for the method.

  ### Examples

      iex> Astro.Solar.sun_geometric_mean_anomaly(0.0)
      357.52911

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 25 (solar coordinates).

  * [Mean anomaly](https://en.wikipedia.org/wiki/Mean_anomaly),
    Wikipedia.

  """
  @spec sun_geometric_mean_anomaly(Time.julian_centuries()) :: float()
  def sun_geometric_mean_anomaly(julian_centuries) do
    anomaly = 357.52911 + julian_centuries * (35_999.05029 - 0.0001537 * julian_centuries)
    Math.mod(anomaly, 360.0)
  end

  @doc """
  Returns the eccentricity of the Earth's orbit.

  ### Arguments

  * `julian_centuries` is any moment in time expressed
    as Julian centuries from J2000.0.

  ### Returns

  * the eccentricity as a unitless `float`. Zero is a circle and values
    between 0 and 1 are ellipses; the Earth's is about 0.0167 and slowly
    decreasing (Meeus, *Astronomical Algorithms*, equation 25.4).

  ### Accuracy

  This is a mean element, not a position. Combined as in Meeus,
  *Astronomical Algorithms*, chapter 25 (the Sun's true longitude is
  the mean longitude plus the equation of the centre, then corrected
  for aberration and nutation), the elements give the Sun's apparent
  longitude to 0.003° RMS and 0.009° at most against JPL over
  1900–2100, the 0.01° Meeus states for the method.

  ### Examples

      iex> Astro.Solar.earth_orbit_eccentricity(0.0)
      0.016708634

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 25 (solar coordinates).

  * [Orbital eccentricity](https://en.wikipedia.org/wiki/Orbital_eccentricity),
    Wikipedia.

  """
  @spec earth_orbit_eccentricity(Time.julian_centuries()) :: float()
  def earth_orbit_eccentricity(julian_centuries) do
    0.016708634 - julian_centuries * (0.000042037 + 0.0000001267 * julian_centuries)
  end

  @doc """
  Returns the Sun's equation of the centre in degrees.

  ### Arguments

  * `julian_centuries` is any moment in time expressed
    as Julian centuries from J2000.0.

  ### Returns

  * the equation of the centre in degrees as a `float`.

  ### Notes

  The equation of the centre is the difference between the true
  anomaly, where the Earth actually is on its ellipse, and the mean
  anomaly, where it would be at a constant speed. Adding it to the mean
  longitude gives the true longitude. This is the series of Meeus,
  *Astronomical Algorithms*, chapter 25, in the mean anomaly.

  ### Accuracy

  This is a mean element, not a position. Combined as in Meeus,
  *Astronomical Algorithms*, chapter 25 (the Sun's true longitude is
  the mean longitude plus the equation of the centre, then corrected
  for aberration and nutation), the elements give the Sun's apparent
  longitude to 0.003° RMS and 0.009° at most against JPL over
  1900–2100, the 0.01° Meeus states for the method.

  ### Examples

      iex> Astro.Solar.sun_equation_of_center(0.0)
      -0.08430148943719645

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 25 (solar coordinates).

  * [Equation of the center](https://en.wikipedia.org/wiki/Equation_of_the_center),
    Wikipedia.

  """
  @spec sun_equation_of_center(Time.julian_centuries()) :: float()
  def sun_equation_of_center(julian_centuries) do
    anomaly = Math.to_radians(sun_geometric_mean_anomaly(julian_centuries))

    :math.sin(anomaly) * (1.914602 - julian_centuries * (0.004817 + 0.000014 * julian_centuries)) +
      :math.sin(2 * anomaly) * (0.019993 - 0.000101 * julian_centuries) +
      :math.sin(3 * anomaly) * 0.000289
  end

  # ── Analytical series ─────────────────────────────────────────────────────────

  @doc """
  Returns the Sun's apparent geocentric ecliptic position from analytical
  series.

  The longitude is the Sun's true geometric longitude from the 49-term
  series of Bretagnon and Simon (as given in *Calendrical Calculations*),
  corrected for aberration and for the nutation in longitude of
  `Astro.Earth.nutation/1`. Over 1900–2100 it agrees with the JPL DE440s
  ephemeris to about 1″ RMS and 3.3″ at most. The latitude is taken as
  zero, since the Sun's never exceeds about 1.2″, and the distance is the
  radius vector of the Keplerian ellipse.

  ### Arguments

  * `t` is a moment (fractional days since the epoch).

  ### Returns

  * `{longitude, latitude, distance}` where `longitude` is in degrees in
    the range 0 to 360, `latitude` is `0.0` and `distance` is in
    astronomical units.

  ### Accuracy

  Against JPL over 1900–2100: longitude 0.76″ RMS and 2.6″ at most,
  with a mean bias of +0.56″, and distance 4,300 km RMS. Between −2000
  and 3000 the series agrees with Meeus's chapter 25 series within
  45″; at ±10,000 years they differ by more than a day of the Sun's
  motion. The [accuracy guide](accuracy.md) gives the details.

  ### Examples

      iex> {longitude, latitude, distance} =
      ...>   Astro.Solar.analytical_solar_ecliptic_position(Astro.Time.j2000())
      iex> {Float.round(longitude, 4), latitude, Float.round(distance, 6)}
      {280.369, 0.0, 0.983308}

  ### Reference

  * Edward M. Reingold and Nachum Dershowitz, *Calendrical
    Calculations*, for the series of Bretagnon and Simon.

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 25 (solar coordinates).

  """
  @doc since: "2.10.0"
  @spec analytical_solar_ecliptic_position(Time.moment()) :: {float(), float(), float()}
  def analytical_solar_ecliptic_position(t) do
    {longitude, distance, _true_obliquity} = analytical_sun(t)
    {longitude, 0.0, distance}
  end

  @doc """
  Returns the Sun's apparent geocentric right ascension, declination and
  distance from analytical series.

  The ecliptic position of `analytical_solar_ecliptic_position/1` is
  rotated to the equator with the true obliquity of the ecliptic by
  `Astro.Coordinates.ecliptic_to_equatorial/3`.

  ### Arguments

  * `t` is a moment (fractional days since the epoch).

  ### Returns

  * `{right_ascension, declination, distance}` where `right_ascension`
    is in degrees in the range 0 to 360, `declination` is in degrees and
    `distance` is in astronomical units.

  ### Accuracy

  Against JPL over 1900–2100: right ascension 0.78″ RMS and
  declination 0.50″ RMS (2.5″ and 1.3″ at most). The
  [accuracy guide](accuracy.md) gives the details.

  ### Examples

      iex> {right_ascension, declination, distance} =
      ...>   Astro.Solar.analytical_solar_position(Astro.Time.j2000())
      iex> {Float.round(right_ascension, 4), Float.round(declination, 4), Float.round(distance, 6)}
      {281.2785, -23.0327, 0.983308}

  ### Reference

  * Edward M. Reingold and Nachum Dershowitz, *Calendrical
    Calculations*, for the series of Bretagnon and Simon.

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 13 (transformation of coordinates).

  """
  @doc since: "2.10.0"
  @spec analytical_solar_position(Time.moment()) :: {float(), float(), float()}
  def analytical_solar_position(t) do
    {longitude, distance, true_obliquity} = analytical_sun(t)

    {right_ascension, declination} =
      Astro.Coordinates.ecliptic_to_equatorial(longitude, 0.0, true_obliquity)

    {right_ascension, declination, distance}
  end

  # The Sun's apparent longitude in degrees, its distance in astronomical
  # units and the true obliquity in degrees, sharing one evaluation of the
  # nutation.
  defp analytical_sun(t) do
    julian_centuries = Time.julian_centuries_from_moment(t)
    {delta_psi, delta_epsilon, mean_obliquity} = Earth.nutation(julian_centuries)

    apparent_longitude =
      sun_true_longitude_series(julian_centuries) + sun_aberration(julian_centuries) +
        Math.to_degrees(delta_psi)

    {Math.mod(apparent_longitude, 360.0), sun_radius_vector(julian_centuries),
     Math.to_degrees(mean_obliquity + delta_epsilon)}
  end

  # The Sun's true geometric longitude referred to the mean equinox of
  # date: a mean motion plus the periodic terms.
  defp sun_true_longitude_series(julian_centuries) do
    periodic =
      Enum.reduce(@sun_longitude_terms, 0.0, fn {coefficient, addend, multiplier}, sum ->
        sum + coefficient * Math.sin(addend + multiplier * julian_centuries)
      end)

    282.7771834 + 36_000.76953744 * julian_centuries + 0.000005729577951308232 * periodic
  end

  # Annual aberration, which displaces the Sun by about −20.5″ in longitude
  # in the direction of the Earth's motion.
  defp sun_aberration(julian_centuries) do
    0.0000974 * Math.cos(177.63 + 35_999.01848 * julian_centuries) - 0.005575
  end

  # The radius vector of the Keplerian ellipse in astronomical units
  # (Meeus, Astronomical Algorithms, equation 25.5), with the true anomaly
  # as the mean anomaly plus the equation of the centre.
  defp sun_radius_vector(julian_centuries) do
    eccentricity = earth_orbit_eccentricity(julian_centuries)

    true_anomaly =
      sun_geometric_mean_anomaly(julian_centuries) + sun_equation_of_center(julian_centuries)

    1.000001018 * (1.0 - eccentricity * eccentricity) /
      (1.0 + eccentricity * Math.cos(true_anomaly))
  end

  # ── Deprecated ────────────────────────────────────────────────────────────────

  @doc false
  @deprecated "Use Astro.Solar.solar_ecliptic_longitude/1, which takes a moment, instead"
  @spec sun_apparent_longitude(Time.julian_centuries()) :: float()
  def sun_apparent_longitude(julian_centuries) do
    apparent_longitude(julian_centuries)
  end

  @doc false
  @deprecated "Use Astro.Solar.solar_position/1, which takes a moment, instead"
  @spec solar_declination(Time.julian_centuries()) :: float()
  def solar_declination(julian_centuries) do
    moment = Time.moment_from_julian_centuries(julian_centuries)
    {_right_ascension, declination, _distance} = apparent_sun_position(moment)
    declination
  end

  @doc false
  @deprecated "Use Astro.Solar.solar_ecliptic_longitude/1 for the Sun's apparent longitude instead"
  @spec sun_true_longitude(Time.julian_centuries()) :: float()
  def sun_true_longitude(julian_centuries) do
    true_longitude(julian_centuries)
  end

  @doc false
  @deprecated "Use Astro.Earth.nutation/1, which returns the obliquity in radians, instead"
  @spec obliquity_correction(Time.julian_centuries()) :: float()
  def obliquity_correction(julian_centuries) do
    {_delta_psi, delta_epsilon, mean_obliquity} = Earth.nutation(julian_centuries)
    Math.to_degrees(mean_obliquity + delta_epsilon)
  end

  @doc false
  @deprecated "Use Astro.Earth.nutation/1, which returns the obliquity in radians, instead"
  @spec mean_obliquity_of_ecliptic(Time.julian_centuries()) :: float()
  def mean_obliquity_of_ecliptic(julian_centuries) do
    {_delta_psi, _delta_epsilon, mean_obliquity} = Earth.nutation(julian_centuries)
    Math.to_degrees(mean_obliquity)
  end

  defp apparent_longitude(julian_centuries) do
    julian_centuries
    |> Time.moment_from_julian_centuries()
    |> solar_ecliptic_longitude()
  end

  # The geometric longitude referred to the mean equinox of date: the
  # apparent longitude without nutation and with aberration restored.
  defp true_longitude(julian_centuries) do
    moment = Time.moment_from_julian_centuries(julian_centuries)
    {longitude, _latitude, distance} = apparent_sun_ecliptic_position(moment)
    {delta_psi, _delta_epsilon, _mean_obliquity} = Earth.nutation(julian_centuries)
    aberration = @aberration_constant / distance
    Math.mod(longitude - Math.to_degrees(delta_psi) + aberration, 360.0)
  end

  @doc """
  Returns the UTC datetime of an equinox or solstice.

  An equinox or solstice is the moment the Sun's apparent ecliptic
  longitude reaches a multiple of 90°: 0° at the March equinox, 90° at
  the June solstice, 180° at the September equinox and 270° at the
  December solstice. It is found by searching for that longitude with
  `solar_ecliptic_longitude_after/2`, starting 20 days before the 1st of
  the month the event falls in, so it uses the same positions as the rest
  of this module: the JPL ephemeris where it covers the year, and the
  analytical series for any other year.

  The month is a date in dynamical time, in which the Sun's motion is
  uniform, so the search starts ΔT earlier in Universal Time. ΔT is about
  a minute today but grows to days thousands of years from the present,
  and far enough back the event falls in the previous year in UTC.

  ### Arguments

  * `year` is an integer Gregorian year within 50,000 years of 2000.

  * `event` is one of `:march`, `:june`, `:september`,
    or `:december` identifying the equinox or solstice.

  ### Returns

  * `{:ok, datetime}` where `datetime` is a `DateTime.t()`
    in UTC.

  * `{:error, :year_out_of_range}` if `year` is more than 50,000
    years from 2000.

  ### Accuracy

  As for `Astro.equinox/3`: within 0.06 s of Skyfield inside the
  ephemeris, and 19 s RMS from JPL with the series outside it.

  ### Examples

      iex> {:ok, dt} = Astro.Solar.equinox_and_solstice(2024, :march)
      iex> {dt.year, dt.month, dt.day}
      {2024, 3, 20}

      iex> {:ok, dt} = Astro.Solar.equinox_and_solstice(-1000, :june)
      iex> {dt.year, dt.month}
      {-1000, 6}

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 27 (equinoxes and solstices).

  """
  @spec equinox_and_solstice(integer(), :march | :june | :september | :december) ::
          {:ok, DateTime.t()} | {:error, :year_out_of_range}

  def equinox_and_solstice(year, event)
      when is_integer(year) and abs(year - 2000) > @equinox_and_solstice_range_years and
             event in [:march, :june, :september, :december] do
    {:error, :year_out_of_range}
  end

  def equinox_and_solstice(year, event)
      when is_integer(year) and event in [:march, :june, :september, :december] do
    {longitude, month} = Map.fetch!(@equinox_and_solstice, event)

    first_of_month = Time.date_time_to_moment(Date.new!(year, month, 1))
    search_start = Time.universal_from_dynamical(first_of_month) - @days_before_search

    longitude
    |> solar_ecliptic_longitude_after(search_start)
    |> Time.date_time_from_moment()
  end
end
