defmodule Astro.Time do
  @moduledoc """
  Time scales, conversions, and calendar utilities for astronomical calculations.

  ## Moments

  A **moment** is the primary internal time representation used throughout
  `Astro`. It is a floating-point number of days since the Gregorian epoch
  (0000-01-01 00:00:00 UTC). The integer part identifies the calendar day;
  the fractional part represents the elapsed fraction of that day since
  midnight.

  The public API in `Astro` accepts `Date` and `DateTime` parameters and
  converts them to moments before delegating to the implementation modules
  (`Astro.Solar`, `Astro.Lunar`, `Astro.Solar.SunRiseSet`,
  `Astro.Lunar.MoonRiseSet`). Those modules work primarily with moments
  and aim to never convert back to `Date` or `DateTime` internally for
  performance reasons.

  Use `date_time_to_moment/1` to convert a `Date` or `DateTime` to a
  moment, and `date_time_from_moment/1` to convert a moment back to a
  UTC `DateTime`.

  ## Time scales

  Six time scales appear in astronomical calculations. Each serves a
  different purpose.

  ### Universal Time (UTC)

  The civil clock time standard. UTC is kept within one second of mean
  solar time at 0° longitude by the occasional insertion of leap seconds.
  It is the base time scale for moments: a moment is always in UTC.

  See: `universal_from_local/2`, `universal_from_standard/2`,
  `universal_from_dynamical/1`.

  ### Standard Time

  UTC adjusted for a named time zone (e.g. `"America/New_York"`),
  including any daylight-saving offset. Standard time has discrete zone
  boundaries and changes at politically determined transition points.

  See: `standard_from_universal/2`, `universal_from_standard/2`.

  ### Local (Mean Solar) Time

  UTC adjusted purely by geographic longitude — what a sundial reads.
  The offset is `longitude / 360` of a day, a smooth function of
  position with no zone boundaries or daylight-saving rules.

  See: `local_from_universal/2`, `universal_from_local/2`.

  ### Dynamical Time

  The uniform time scale used for computing planetary and lunar orbits.
  In Astro, "dynamical time" refers to TDB (Barycentric Dynamical
  Time) — the time argument expected by JPL ephemerides.

  Two representations coexist:

    * **Moment-domain** — `dynamical_from_universal/1` adds ΔT (as a
      fraction of a day) to a UTC moment, producing a dynamical moment
      used by the Meeus-era polynomial series via
      `julian_centuries_from_moment/1`.

    * **Seconds-past-J2000.0** — `dynamical_time_from_moment/1` converts
      a UTC moment to TDB seconds past J2000.0, the scale used directly
      by the SPK kernel. `dynamical_time_to_moment/1` inverts it.

  Both representations derive ΔT from the unified `delta_t/1` function.

  ### Terrestrial Time (TT)

  A uniform atomic time scale defined on Earth's geoid, the modern
  successor to Ephemeris Time (ET). TT is related to International
  Atomic Time (TAI) by a fixed offset: TT = TAI + 32.184 s. For
  solar-system calculations at Earth's distance, TT ≈ TDB to within
  ~1.7 ms, and Astro treats them as identical.

  The `DateTime` conversion `utc_date_time_from_dynamical_date_time/1`
  delegates to `universal_from_dynamical/1` internally.

  ### Sidereal Time

  Measures Earth's rotation relative to the stars rather than the Sun.
  A sidereal day is ~3 minutes 56 seconds shorter than a solar day.
  Greenwich Mean Sidereal Time (GMST) is used to convert between
  equatorial coordinates and the local horizon; Greenwich Apparent
  Sidereal Time (GAST) adds the equation of the equinoxes (nutation
  in right ascension).

  Functions: `greenwich_mean_sidereal_time/1`,
  `local_sidereal_time/2`, `mean_sidereal_from_moment/1`,
  `apparent_sidereal_from_moment/1`. See also `Astro.Coordinates.gast/1`.

  ## Time scale conversion table

  The table below shows how to convert from one time scale (row) to
  another (column). Each cell describes the conversion algorithm.
  A dash (—) marks the identity diagonal.

  | From \\ To          | Universal (UTC)  | Standard            | Local               | Dynamical           | Terrestrial         | Sidereal              |
  |:--------------------|:-----------------|:--------------------|:--------------------|:--------------------|:--------------------|:----------------------|
  | **Universal** (UTC) | —                | + zone offset       | + longitude/360     | + ΔT                | + ΔT (≈ dynamical)  | GMST polynomial in UTC |
  | **Standard**        | − zone offset    | —                   | − zone + long/360   | − zone + ΔT         | − zone + ΔT         | via UTC then GMST     |
  | **Local**           | − longitude/360  | − long/360 + zone   | —                   | − long/360 + ΔT     | − long/360 + ΔT     | via UTC then GMST     |
  | **Dynamical**       | − ΔT             | − ΔT + zone         | − ΔT + long/360     | —                   | identity (≈)        | via UTC then GMST     |
  | **Terrestrial**     | − ΔT (≈ dyn)     | − ΔT + zone         | − ΔT + long/360     | identity (≈)        | —                   | via UTC then GMST     |
  | **Sidereal**        | not invertible†  | not invertible†     | not invertible†     | not invertible†     | not invertible†     | —                     |

  **Notes:**

  * **zone offset** = UTC offset + DST offset for the named time zone,
    looked up via the configured `TimeZoneDatabase`.
  * **longitude/360** = fraction of a day corresponding to the observer's
    geographic longitude (west negative).
  * **ΔT** = TT − UTC in seconds, converted to fractional days by
    dividing by 86400. Computed by `delta_t/1`.
  * **Terrestrial ≈ Dynamical**: TT and TDB differ by at most ~1.7 ms;
    Astro treats them as identical.
  * **† Sidereal → other**: sidereal time is not uniquely invertible
    because multiple UTC instants map to the same sidereal angle within
    a sidereal day. In practice, sidereal time is computed *from* UTC
    for a known date, not converted back.

  ## ΔT

  ΔT (TT − UTC) is the difference between the uniform dynamical time
  scale and civil clock time. It varies as Earth's rotation rate changes
  due to tidal friction and other geophysical effects. The unified
  `delta_t/1` function returns ΔT in seconds for a given decimal year,
  drawing on IERS observations (1972–2025), the Meeus biennial table
  (1620–1971), and polynomial approximations for earlier and later dates.

  ## Julian day system

  The Julian day system provides a continuous day count independent of
  any calendar. It is the standard time-keeping framework in positional
  astronomy.

  ### Julian Day (JD)

  A continuous count of days (and fractions) from an epoch set at
  Greenwich noon on 1 January 4713 BC (Julian proleptic calendar).
  Day boundaries fall at noon, not midnight — JD 2451545.0 corresponds
  to 2000-01-01 12:00:00 TT.

  Functions: `julian_day_from_date/1`, `date_time_from_julian_days/1`,
  `date_from_julian_days/1`.

  ### J2000.0

  The standard astronomical epoch: 2000 January 1.5 TT (Julian Day
  2451545.0). Precession angles, nutation series, and ephemeris
  polynomials are all referenced to this epoch. Dynamical time in
  this library is expressed as seconds past J2000.0.

  Constant: `j2000/0` (returns the moment for J2000.0).

  ### Modified Julian Day (MJD)

  JD − 2400000.5. This shifts the day boundary from noon to midnight
  and produces smaller numbers, convenient for modern dates. MJD 0
  corresponds to 1858-11-17 00:00:00 UTC.

  Function: `mjd/1`.

  ### Julian Centuries

  A Julian century is exactly 36525 days (100 Julian years of 365.25
  days each). Precession and nutation polynomials are evaluated in
  Julian centuries from J2000.0. Two conversion paths exist:

    * `julian_centuries_from_julian_day/1` — converts a Julian day
      directly.
    * `julian_centuries_from_moment/1` — converts a UTC moment by
      first applying ΔT to obtain a dynamical moment.
    * `julian_centuries_from_dynamical_time/1` — converts dynamical
      time (seconds past J2000.0) to Julian centuries.

  """

  alias Astro.{Guards, Location, Math}
  import Astro.Math, only: [deg: 1, mod: 2]

  @typedoc """
  A time is a floating point number of
  days since 0000-01-01 including the fractional
  part of a day.
  """
  @type time() :: number()

  @typedoc "A number of days as a float"
  @type days() :: number()

  @typedoc "A number of hours as a float"
  @type hours() :: number()

  @typedoc "A number of minutes as a float"
  @type minutes() :: number()

  @typedoc "A number of seconds as a float"
  @type seconds() :: number()

  @typedoc "A time of day as a float fraction of a day"
  @type fraction_of_day() :: number()

  @typedoc "A tuple of integer hours, integer minutes and integer seconds"
  @type hms() :: {Calendar.hour(), Calendar.minute(), Calendar.second()}

  @typedoc """
  A float number of days since the Julian epoch.

  The current Julian epoch is defined to have been
  noon on January 1, 2000. This epoch is
  denoted J2000 and has the exact Julian day
  number `2,451,545.0`.

  """
  @type julian_days() :: number()

  @typedoc """
  The float number of Julian centuries.

  Since there are 365.25 days in a Julian year,
  a Julian century has 36,525 days.
  """
  @type julian_centuries() :: number()

  @typedoc """
  A moment is a floating point representation of
  the fraction of a day.
  """
  @type moment() :: number()

  @typedoc """
  Season expressed as a non-negative number
  that is <= 360 representing the sun angle of incidence
  (the angle at which the sun hits the earth).
  """
  @type season() :: Astro.angle()

  @typedoc "A time zone name as a string"
  @type zone_name() :: binary()

  @julian_day_jan_1_2000 2_451_545
  @julian_days_per_century 36_525.0
  @julian_epoch_days 1_721_425.5

  # IERS-observed ΔT values (TT − UT1 ≈ TT − UTC to within 0.9 s),
  # one value per year at January 1, 1972–2025.
  # Source: IERS Earth Orientation Parameters, Bulletin A/B.
  # Each row spans a decade (10 annual entries); first year shown in comment.
  @iers_first_year 1972
  @iers_last_year 2025
  @iers_delta_t_table """
                        42.23 43.37 44.49 45.48 46.46 47.52 48.53 49.59 50.54 51.38
                        52.17 52.96 53.79 54.34 54.87 55.32 55.82 56.30 56.86 57.57
                        58.31 59.12 59.98 60.78 61.63 62.29 62.97 63.47 63.83 64.09
                        64.30 64.47 64.57 64.69 64.85 65.15 65.46 65.78 66.07 66.32
                        66.60 66.91 67.28 67.64 68.10 68.59 68.97 69.22 69.36 69.36
                        69.18 69.04 69.18 69.30
                      """
                      |> String.split()
                      |> Enum.map(&String.to_float/1)
                      |> Enum.with_index(@iers_first_year)
                      |> Map.new(fn {val, year} -> {year, val} end)

  # After the IERS table, ΔT is joined smoothly to the long-term parabola of
  # Morrison and Stephenson (2004), reaching it at this year and following it
  # after. The join starts from the last IERS value and the mean rate over
  # the table's last five years.
  @long_term_join_year 2150
  @iers_recent_rate (@iers_delta_t_table[@iers_last_year] -
                       @iers_delta_t_table[@iers_last_year - 5]) / 5

  @jd_j2000 2_451_545.0

  # Offset from Gregorian day 0 (0000-01-01) to JD 0.
  @jd_gregorian_epoch 1_721_059.5
  @utc_zone "Etc/UTC"

  @minutes_per_degree 4
  @seconds_per_minute 60
  @seconds_per_hour @seconds_per_minute * 60
  @seconds_per_day @seconds_per_hour * 24
  @minutes_per_day 1440.0
  @minutes_per_hour 60.0
  @hours_per_day 24.0

  # Mean synodic month in days. Meeus Ch. 49
  @mean_synodic_month 29.530588861

  # Mean tropical year in days
  @mean_tropical_year 365.242189

  @doc false
  def hr(x), do: x / hours_per_day()
  # def mn(x), do: x / hours_per_day() / minutes_per_hour()
  # def sec(x), do: x / hours_per_day() / minutes_per_hour() / seconds_per_minute()
  # def secs(x), do: x / seconds_per_hour()
  # def mins(x), do: x / minutes_per_hour()

  @doc false
  def seconds_per_day, do: @seconds_per_day

  @doc false
  def minutes_per_day, do: @minutes_per_day

  @doc false
  def hours_per_day, do: @hours_per_day

  @doc false
  def seconds_per_hour, do: @seconds_per_hour

  @doc false
  def seconds_per_minute, do: @seconds_per_minute

  @doc false
  def minutes_per_hour, do: @minutes_per_hour

  @doc false
  def julian_epoch_days, do: @julian_epoch_days

  @doc false
  def julian_day_jan_1_2000, do: @julian_day_jan_1_2000

  @doc false
  def julian_days_per_century, do: @julian_days_per_century

  @doc false
  def days_from_minutes(minutes), do: minutes / @minutes_per_day

  @doc """
  Returns the mean synodic month: the mean time from one new moon to
  the next, in days.

  A single lunation is from about 6 hours shorter to 7 hours longer
  than the mean, 29.27 to 29.83 days over 1900–2100, as the Moon's and
  the Earth's orbits are eccentric, so the mean is a step between
  lunations, not the length of any one of them. Lunisolar calendars use
  it to count and estimate lunations.

  ### Returns

  * The mean synodic month in days, `29.530588861`.

  ### Examples

      iex> Astro.Time.mean_synodic_month()
      29.530588861

  ### Reference

  * Jean Meeus, *Astronomical Algorithms*, 2nd edition (1998),
    chapter 49 (phases of the Moon).

  """
  @doc since: "2.10.0"
  @spec mean_synodic_month() :: float()
  def mean_synodic_month do
    @mean_synodic_month
  end

  @doc """
  Returns the mean tropical year: the mean time for the Sun's ecliptic
  longitude to advance 360°, in days.

  It is the mean over the whole orbit: the year from one March
  equinox to the next is about 16 seconds longer, and from one June
  solstice to the next about 48 seconds shorter, as the Earth's orbit
  is eccentric. Solar and
  lunisolar calendars use it to estimate when the Sun reaches a
  longitude, before refining the moment from the Sun's position.

  ### Returns

  * The mean tropical year in days, `365.242189`.

  ### Examples

      iex> Astro.Time.mean_tropical_year()
      365.242189

  ### Reference

  * Edward M. Reingold and Nachum Dershowitz, *Calendrical
    Calculations*, 4th edition (2018).

  """
  @doc since: "2.10.0"
  @spec mean_tropical_year() :: float()
  def mean_tropical_year do
    @mean_tropical_year
  end

  @doc """
  Returns the dynamical moment for a given universal (UTC) moment.

  Adds ΔT (converted to a fraction of a day) to the UTC moment,
  producing a dynamical moment suitable for evaluating Meeus-era
  polynomial series via `julian_centuries_from_moment/1`.

  ### Arguments

  * `t` is a moment (float Gregorian days since 0000-01-01) in UTC.

  ### Returns

  * A moment in the dynamical time scale (float Gregorian days).

  ### Examples

      iex> t = Astro.Time.date_time_to_moment(~U[2000-01-01 12:00:00Z])
      iex> dt = Astro.Time.dynamical_from_universal(t)
      iex> Float.round(dt - t, 6)
      0.000739

  """
  @spec dynamical_from_universal(time()) :: time()
  def dynamical_from_universal(t) do
    t + delta_t(delta_t_year(t)) / @seconds_per_day
  end

  @doc """
  Returns the universal (UTC) moment for a given dynamical moment.

  Subtracts ΔT (converted to a fraction of a day) from a dynamical
  moment, recovering the corresponding UTC moment.

  ### Arguments

  * `t` is a moment (float Gregorian days since 0000-01-01) in
    dynamical time.

  ### Returns

  * A moment in the UTC time scale (float Gregorian days).

  ### Examples

      iex> t = Astro.Time.date_time_to_moment(~U[2000-01-01 12:00:00Z])
      iex> dyn = Astro.Time.dynamical_from_universal(t)
      iex> Astro.Time.universal_from_dynamical(dyn)
      730485.5

  """
  @spec universal_from_dynamical(time()) :: time()
  def universal_from_dynamical(t) do
    t - delta_t(delta_t_year(t)) / @seconds_per_day
  end

  # The decimal year ΔT is looked up by: the Gregorian year of the moment's
  # day, offset from the middle of that year (1 July). Both come from integer
  # day arithmetic on the day number (days since 0000-01-01), so every call
  # stays in integers until the final division.
  defp delta_t_year(t) do
    day = floor(t)
    year = gregorian_year(day)
    year + (0.5 - (july_first(year) - day) / 365.25)
  end

  # The Gregorian year containing a day number: Calendrical Calculations'
  # gregorian-year-from-fixed, counting from 0001-01-01 (day 366).
  defp gregorian_year(day) do
    d0 = day - 366
    n400 = Integer.floor_div(d0, 146_097)
    d1 = Integer.mod(d0, 146_097)
    n100 = div(d1, 36_524)
    d2 = rem(d1, 36_524)
    n4 = div(d2, 1_461)
    n1 = div(rem(d2, 1_461), 365)
    year = 400 * n400 + 100 * n100 + 4 * n4 + n1

    if n100 == 4 or n1 == 4, do: year, else: year + 1
  end

  # The day number of 1 July in a Gregorian year: 1 January follows 365 days
  # for each earlier year plus their leap days (year 0 is a leap year), and
  # 1 July is 181 days after it, or 182 in a leap year.
  defp july_first(year) do
    prior = year - 1

    january_first =
      365 * year + Integer.floor_div(prior, 4) - Integer.floor_div(prior, 100) +
        Integer.floor_div(prior, 400) + 1

    leap_day = if Calendar.ISO.leap_year?(year), do: 1, else: 0
    january_first + 181 + leap_day
  end

  @doc """
  Returns the local mean solar time for a given universal (UTC) moment
  and location.

  Local mean solar time is UTC plus an offset derived purely from
  geographic longitude (`longitude / 360` of a day). This is distinct
  from standard time, which uses named time zone boundaries and
  daylight-saving rules.

  ### Arguments

  * `t` is a moment (float Gregorian days since 0000-01-01) in UTC.

  * `location` is a `Geo.PointZ` with `{longitude, latitude, altitude}`.

  ### Returns

  * A moment in local mean solar time (float Gregorian days).

  ### Examples

      iex> location = %Geo.PointZ{coordinates: {-90.0, 40.0, 0.0}}
      iex> t = 740047.5
      iex> Astro.Time.local_from_universal(t, location)
      740047.25

  """
  @spec local_from_universal(time(), Geo.PointZ.t()) :: time()
  def local_from_universal(t, %Geo.PointZ{coordinates: {longitude, _latitude, _altitude}}) do
    t + offset_from_longitude(longitude)
  end

  @doc """
  Returns the universal (UTC) moment for a given local mean solar
  time moment and location.

  Subtracts the longitude-based offset (`longitude / 360` of a day)
  from the local time to recover UTC. This is the inverse of
  `local_from_universal/2`.

  ### Arguments

  * `t` is a moment (float Gregorian days since 0000-01-01) in
    local mean solar time.

  * `location` is a `Geo.PointZ` with `{longitude, latitude, altitude}`.

  ### Returns

  * A moment in UTC (float Gregorian days).

  ### Examples

      iex> location = %Geo.PointZ{coordinates: {-90.0, 40.0, 0.0}}
      iex> local_t = 740047.25
      iex> Astro.Time.universal_from_local(local_t, location)
      740047.5

  """
  @spec universal_from_local(time(), Geo.PointZ.t()) :: time()
  def universal_from_local(t, %Geo.PointZ{coordinates: {longitude, _latitude, _altitude}}) do
    t - offset_from_longitude(longitude)
  end

  @doc """
  Returns the standard time moment for a given universal (UTC) moment
  and time zone name or time zone offset.

  Standard time is UTC adjusted by the named time zone's UTC offset
  and any daylight-saving offset in effect at the given instant.

  ### Arguments

  * `t` is a moment (float Gregorian days since 0000-01-01) in UTC.

  * `zone_name` is either a time zone name string
    (e.g. `"America/New_York"`) or a numeric offset in fractional days.

  ### Returns

  * A moment in standard time (float Gregorian days).

  ### Examples

      iex> t = Astro.Time.date_time_to_moment(~U[2024-01-15 12:00:00Z])
      iex> Astro.Time.standard_from_universal(t, "Australia/Sydney")
      739265.9200462963

      iex> t = Astro.Time.date_time_to_moment(~U[2024-01-15 12:00:00Z])
      iex> standard = Astro.Time.standard_from_universal(t, 0.25)
      iex> standard - t
      0.25

  """
  @spec standard_from_universal(time(), zone_name() | number()) :: time()
  def standard_from_universal(t, zone_name) when is_binary(zone_name) do
    case offset_for_zone(t, zone_name) do
      {:ok, offset} -> t + offset
      {:error, reason} -> raise ArgumentError, inspect(reason)
    end
  end

  def standard_from_universal(t, offset) when is_number(offset) do
    t + offset
  end

  @doc """
  Returns the universal (UTC) moment for a given standard time moment
  and time zone.

  Subtracts the time zone offset (UTC offset + DST) from the standard
  time moment to recover UTC. This is the inverse of
  `standard_from_universal/2`.

  ### Arguments

  * `t` is a moment (float Gregorian days since 0000-01-01) in
    standard time.

  * `zone_name` is either a time zone name string
    (e.g. `"America/New_York"`) or a numeric offset in fractional days.

  ### Returns

  * A moment in UTC (float Gregorian days).

  ### Examples

      iex> t = 740047.75
      iex> utc = Astro.Time.universal_from_standard(t, 0.25)
      iex> t - utc
      0.25

  """
  @spec universal_from_standard(time(), zone_name() | number()) :: time()
  def universal_from_standard(t, zone_name) when is_binary(zone_name) do
    case offset_for_zone(t, zone_name) do
      {:ok, offset} -> t - offset
      {:error, reason} -> raise ArgumentError, inspect(reason)
    end
  end

  def universal_from_standard(t, offset) when is_number(offset) do
    t - offset
  end

  @doc """
  Returns the mean sidereal time at Greenwich, in degrees, for a moment
  in Universal Time.

  This is Meeus's equation 12.4, as Calendrical Calculations'
  `sidereal-from-moment` uses it.

  ### Arguments

  * `t` is a `t:moment/0` in Universal Time.

  ### Returns

  * The mean sidereal time as a float in degrees, from 0.0 to 360.0.

  ### Examples

  Meeus's example 12.b, 1987 April 10 at 19:21 UT, is 128.7378734°:

      iex> ~U[1987-04-10 19:21:00Z]
      ...> |> Astro.Time.date_time_to_moment()
      ...> |> Astro.Time.mean_sidereal_from_moment()
      ...> |> Float.round(7)
      128.7378733

  """
  @spec mean_sidereal_from_moment(moment()) :: float()
  def mean_sidereal_from_moment(t) do
    # Sidereal time follows the Earth's rotation, so it is measured in
    # Universal Time. Centuries of dynamical time, which add ΔT, put the
    # result some 0.27° ahead.
    c = (t - j2000()) / @julian_days_per_century

    terms =
      Enum.map(
        [280.46061837, 36_525 * 360.98564736629, 0.000387933, -1 / 38_710_000.0],
        &Math.deg/1
      )

    mod(Math.poly(c, terms), 360)
  end

  @doc """
  Returns the apparent sidereal time at Greenwich, in degrees, for a
  moment in Universal Time.

  The apparent sidereal time is the mean sidereal time corrected by the
  equation of the equinoxes, the nutation in longitude projected onto the
  equator. It is computed by `Astro.Coordinates.gast/1`.

  ### Arguments

  * `t` is a `t:moment/0` in Universal Time.

  ### Returns

  * The apparent sidereal time as a float in degrees, from 0.0 to 360.0.

  ### Examples

  Meeus's example 12.a, 1987 April 10 at 0h UT, is 197.6922296°. He
  used the IAU 1980 nutation; with the IAU 2000B nutation the equation
  of the equinoxes moves by about 6 milliarcseconds:

      iex> ~U[1987-04-10 00:00:00Z]
      ...> |> Astro.Time.date_time_to_moment()
      ...> |> Astro.Time.apparent_sidereal_from_moment()
      ...> |> Float.round(7)
      197.6922315

  """
  @spec apparent_sidereal_from_moment(moment()) :: float()
  def apparent_sidereal_from_moment(t) do
    t
    |> dynamical_time_from_moment()
    |> Astro.Coordinates.gast()
  end

  @doc """
  Returns the Greenwich Mean Sidereal Time (GMST) in degrees for a
  given datetime.

  GMST measures Earth's rotation relative to the stars. It is the
  hour angle of the mean vernal equinox at the Greenwich meridian.

  ### Arguments

  * `date_time` is any `t:Calendar.datetime/0`. If not already in UTC,
    it is converted to UTC before computation.

  ### Returns

  * GMST in degrees (float, typically 0–360).

  ### Examples

      iex> gmst = Astro.Time.greenwich_mean_sidereal_time(~U[2000-01-01 12:00:00Z])
      iex> Float.round(gmst, 4)
      280.4606

  """
  @doc since: "0.11.0"
  @spec greenwich_mean_sidereal_time(Calendar.datetime()) :: moment()

  # `date_time_to_moment/1` shifts to `Etc/UTC`, which every time zone database
  # knows, and reads the date through its own calendar, so no conversion is
  # needed first. Shifting to "UTC" instead raised under Elixir's default
  # `Calendar.UTCOnlyTimeZoneDatabase`, which knows only `Etc/UTC`.
  def greenwich_mean_sidereal_time(date_time) do
    date_time
    |> date_time_to_moment()
    |> mean_sidereal_from_moment()
  end

  @doc """
  Returns the local sidereal time in degrees for a given location
  and datetime.

  Local sidereal time is GMST plus the observer's geographic
  longitude.

  ### Arguments

  * `location` is any `t:Astro.location/0` (a `Geo.Point`,
    `Geo.PointZ`, or `{longitude, latitude}` tuple).

  * `date_time` is any `t:Calendar.datetime/0`.

  ### Returns

  * Local sidereal time in degrees (float).

  ### Examples

      iex> lst = Astro.Time.local_sidereal_time({0.0, 51.5}, ~U[2000-01-01 12:00:00Z])
      iex> Float.round(lst, 4)
      280.4606

  """
  @doc since: "0.11.0"
  @spec local_sidereal_time(Astro.location(), Calendar.datetime()) :: moment()

  def local_sidereal_time(location, date_time) do
    %Geo.PointZ{coordinates: {longitude, _latitude, _altitude}} =
      Location.normalize_location(location)

    date_time
    |> greenwich_mean_sidereal_time()
    |> Kernel.+(longitude)
  end

  @doc """
  Returns the local mean solar time offset from UTC as a fraction
  of a day for a given longitude.

  The offset is `longitude / 360` of a day. West longitudes
  (negative) produce negative offsets, east longitudes produce
  positive offsets.

  ### Arguments

  * `longitude` is a `t:Geo.Point.t/0` or `t:Geo.PointZ.t/0`, or a
    numeric longitude in degrees (west negative, east positive).

  ### Returns

  * The offset as a fraction of a day (float). For example, −90°
    returns −0.25 (6 hours behind UTC).

  ### Examples

      iex> Astro.Time.offset_from_longitude(-90.0)
      -0.25

      iex> Astro.Time.offset_from_longitude(180.0)
      0.5

      iex> Astro.Time.offset_from_longitude(%Geo.Point{coordinates: {35.2137, 31.7683}})
      ...> |> Kernel.*(86_400)
      ...> |> round()
      8451

  """
  @spec offset_from_longitude(Geo.Point.t() | Geo.PointZ.t() | Astro.longitude()) :: moment()
  def offset_from_longitude(%Geo.PointZ{coordinates: {longitude, _latitude, _altitude}}) do
    offset_from_longitude(longitude)
  end

  def offset_from_longitude(%Geo.Point{coordinates: {longitude, _latitude}}) do
    offset_from_longitude(longitude)
  end

  def offset_from_longitude(longitude) when is_number(longitude) do
    longitude / deg(360.0)
  end

  @doc """
  Returns the astronomical Julian day number for a given date.

  ### Arguments

  * `date` is any `t:Calendar.date/0`.

  ### Returns

  * The Julian day as a `float`. The `.5` fractional part
    reflects the Julian day convention of starting at noon.

  ### Examples

      iex> Astro.Time.julian_day_from_date(~D[2019-12-05])
      2458822.5

      iex> Astro.Time.julian_day_from_date(~D[2000-01-01])
      2451544.5

  """
  @spec julian_day_from_date(Calendar.date()) :: julian_days()
  def julian_day_from_date(%{year: year, month: month, day: day, calendar: Calendar.ISO}) do
    div(1461 * (year + 4800 + div(month - 14, 12)), 4) +
      div(367 * (month - 2 - 12 * div(month - 14, 12)), 12) -
      div(3 * div(year + 4900 + div(month - 14, 12), 100), 4) +
      day - 32_075 - 0.5
  end

  def julian_day_from_date(%{year: _, month: _, day: _, calendar: _} = date) do
    {:ok, iso_date} = Date.convert(date, Calendar.ISO)
    julian_day_from_date(iso_date)
  end

  @doc """
  Returns the astronomical Julian day for a date.

  An alias for `julian_day_from_date/1`.

  ### Arguments

  * `date` is any `t:Calendar.date/0`.

  ### Returns

  * The Julian day at the start of `date`, as a float.

  ### Examples

      iex> Astro.Time.ajd(~D[2000-01-01])
      2451544.5

  """
  defdelegate ajd(date), to: __MODULE__, as: :julian_day_from_date

  @doc """
  Returns Julian centuries from J2000.0 for a given Julian day.

  ### Arguments

  * `julian_day` is a Julian day number (float) such as returned
    from `julian_day_from_date/1`.

  ### Returns

  * Julian centuries from J2000.0 as a `float`.

  ### Examples

      iex> Astro.Time.julian_centuries_from_julian_day(2451545.0)
      0.0

      iex> Float.round(Astro.Time.julian_centuries_from_julian_day(2451545.0 + 36525.0), 1)
      1.0

  """
  def julian_centuries_from_julian_day(julian_day) do
    (julian_day - @julian_day_jan_1_2000) / @julian_days_per_century
  end

  @doc """
  Returns Julian centuries from J2000.0 for a given UTC moment.

  First converts the UTC moment to a dynamical moment (by adding ΔT),
  then computes Julian centuries from J2000.0. This is the time
  argument expected by Meeus-era polynomial series for precession,
  nutation, and orbital elements.

  ### Arguments

  * `t` is a moment (float Gregorian days since 0000-01-01) in UTC.

  ### Returns

  * Julian centuries from J2000.0 as a `float`.

  ### Examples

      iex> t = Astro.Time.date_time_to_moment(~U[2000-01-01 12:00:00Z])
      iex> Float.round(Astro.Time.julian_centuries_from_moment(t), 6)
      0.0

  """
  def julian_centuries_from_moment(t) do
    (dynamical_from_universal(t) - j2000()) / @julian_days_per_century
  end

  @doc """
  Returns the moment (UT) corresponding to a given number of Julian
  centuries from J2000.0.

  This is the inverse of `julian_centuries_from_moment/1`.

  ### Arguments

  * `julian_centuries` is a float number of Julian centuries from
    J2000.0.

  ### Returns

  * The moment (fractional days since epoch) as a `float`.

  ### Examples

      iex> moment = Astro.Time.moment_from_julian_centuries(0.0)
      iex> Astro.Time.julian_centuries_from_moment(moment) |> Float.round(10)
      0.0

  """
  @spec moment_from_julian_centuries(julian_centuries()) :: moment()
  def moment_from_julian_centuries(julian_centuries) do
    universal_from_dynamical(julian_centuries * @julian_days_per_century + j2000())
  end

  @doc """
  Returns the J2000.0 epoch as a moment (Gregorian days since
  0000-01-01).

  J2000.0 is 2000 January 1.5 TT (noon on January 1, 2000). This
  is the standard reference epoch for precession, nutation, and
  ephemeris polynomials.

  ### Returns

  * The J2000.0 moment as a `float` (730485.5).

  ### Examples

      iex> Astro.Time.j2000()
      730485.5

  """
  @new_year_2000 Date.new!(2000, 1, 1)
  @j2000 Date.to_gregorian_days(@new_year_2000) + 0.5

  def j2000 do
    @j2000
  end

  @doc """
  Returns the Julian day for a given number of Julian centuries
  from J2000.0.

  This is the inverse of `julian_centuries_from_julian_day/1`.

  ### Arguments

  * `julian_centuries` is a float number of Julian centuries from
    J2000.0.

  ### Returns

  * The Julian day as a `float`.

  ### Examples

      iex> Astro.Time.julian_day_from_julian_centuries(0.0)
      2451545.0

      iex> Astro.Time.julian_day_from_julian_centuries(1.0)
      2488070.0

  """
  @spec julian_day_from_julian_centuries(julian_centuries()) :: julian_days()
  def julian_day_from_julian_centuries(julian_centuries) do
    julian_centuries * @julian_days_per_century + @julian_day_jan_1_2000
  end

  @doc """
  Returns a UTC datetime for a given Julian day number.

  ### Arguments

  * `julian_day` is a Julian day number as a `float`.

  ### Returns

  * `{:ok, datetime}` — a `t:DateTime.t/0` in the UTC time zone.

  ### Examples

      iex> Astro.Time.date_time_from_julian_days(2458822.5)
      {:ok, ~U[2019-12-05 00:00:00Z]}

      iex> Astro.Time.date_time_from_julian_days(2451545.0)
      {:ok, ~U[2000-01-01 12:00:00Z]}

  """
  @spec date_time_from_julian_days(julian_days()) :: {:ok, Calendar.datetime()}
  def date_time_from_julian_days(julian_days) when is_float(julian_days) do
    z = trunc(julian_days + 0.5)
    f = julian_days + 0.5 - z

    # Always use the proleptic-Gregorian branch so the result matches
    # `julian_day_from_date/1` (which is proleptic-Gregorian for all years)
    # and round-trips cleanly across the historical 1582-10-15 reform date.
    alpha = trunc((z - 1_867_216.25) / 36_524.25)
    a = z + 1 + alpha - trunc(alpha / 4.0)

    b = a + 1_524
    c = trunc((b - 122.1) / 365.25)
    d = trunc(365.25 * c)
    e = trunc((b - d) / 30.6001)
    dt = b - d - trunc(30.6001 * e) + f
    month = e - if(e < 13.5, do: 1, else: 13)
    year = c - if(month > 2.5, do: 4716, else: 4715)
    day = trunc(dt)

    h = 24 * (dt - day)
    hours = trunc(h)
    m = 60 * (h - hours)
    minutes = trunc(m)
    seconds = trunc(60 * (m - minutes))

    {:ok, date} = Date.new(year, month, day)
    {:ok, time} = Time.new(hours, minutes, seconds)
    {:ok, naive_datetime} = NaiveDateTime.new(date, time)

    date_time_in_utc(naive_datetime)
  end

  @doc """
  Returns the date for a given Julian day number.

  The Julian day is rounded to the nearest integer before
  conversion. This is suitable when only the calendar date is
  needed, without time-of-day information.

  ### Arguments

  * `julian_day` is a Julian day number (float or integer).

  ### Returns

  * `{:ok, date}` — a `t:Date.t/0`.

  ### Examples

      iex> Astro.Time.date_from_julian_days(2458822.5)
      {:ok, ~D[2019-12-05]}

  """
  def date_from_julian_days(julian_days) do
    julian_days = round(julian_days)

    f = julian_days + 1_401 + div(div(4 * julian_days + 274_277, 146_097) * 3, 4) - 38
    e = 4 * f + 3
    g = rem(e, 1_461) |> div(4)
    h = 5 * g + 2

    day = rem(h, 153) |> div(5) |> Kernel.+(1)
    month = rem(div(h, 153) + 2, 12) + 1
    year = div(e, 1_461) - 4_716 + div(14 - month, 12)

    Date.new(year, month, day)
  end

  @doc """
  Returns a UTC datetime for a given dynamical time datetime.

  Converts a `DateTime` whose clock reading is in dynamical time
  (TDB ≈ TT) to the corresponding UTC `DateTime` by subtracting
  ΔT. Internally delegates to `universal_from_dynamical/1`.

  ### Arguments

  * `datetime` is a `DateTime` whose clock reading is in dynamical
    time (TDB seconds, equivalently Terrestrial Time).

  ### Returns

  * `{:ok, utc_datetime}` — the corresponding UTC `DateTime`.

  ### Examples

      iex> {:ok, dyn} = Astro.Time.date_time_from_julian_days(2451545.0)
      iex> {:ok, utc} = Astro.Time.utc_date_time_from_dynamical_date_time(dyn)
      iex> DateTime.truncate(utc, :second)
      ~U[2000-01-01 11:58:56Z]

  """
  @spec utc_date_time_from_dynamical_date_time(Calendar.datetime()) :: {:ok, Calendar.datetime()}
  def utc_date_time_from_dynamical_date_time(datetime) do
    dyn_moment = date_time_to_moment(datetime)
    utc_moment = universal_from_dynamical(dyn_moment)
    date_time_from_moment(utc_moment)
  end

  @doc """
  Returns the Modified Julian Day (MJD) for a given date.

  MJD is JD − 2400000.5, shifting the day boundary from noon to
  midnight and producing smaller numbers. MJD 0 corresponds to
  1858-11-17 00:00:00 UTC.

  ### Arguments

  * `date` is any `t:Calendar.date/0`.

  ### Returns

  * The Modified Julian Day as a `float`.

  ### Examples

      iex> Astro.Time.mjd(~D[2019-12-05])
      58822.0

  """
  @spec mjd(Calendar.date()) :: julian_days()
  def mjd(date) do
    ajd(date) - 2_400_000.5
  end

  @doc """
  Returns a UTC datetime by combining a date with a float number
  of hours since midnight.

  ### Arguments

  * `time_of_day` is a float number of hours since midnight
    (e.g. 13.5 for 1:30 PM).

  * `date` is any `t:Calendar.date/0`.

  ### Returns

  * `{:ok, datetime}` — a `t:DateTime.t/0` in UTC.

  * `{:error, reason}` if `date` is not a valid date or `time_of_day`
    is 24 hours or more.

  ### Examples

      iex> {:ok, dt} = Astro.Time.hours_and_date_to_date_time(12.0, ~D[2024-06-21])
      iex> DateTime.truncate(dt, :second)
      ~U[2024-06-21 12:00:00Z]

  """
  @spec hours_and_date_to_date_time(hours(), Calendar.date()) ::
          {:ok, DateTime.t()} | {:error, atom()}
  def hours_and_date_to_date_time(time_of_day, %{year: year, month: month, day: day}) do
    with {hours, minutes, seconds} <- hours_to_hms(time_of_day),
         {:ok, naive_datetime} <- NaiveDateTime.new(year, month, day, hours, minutes, seconds, 0) do
      date_time_in_utc(naive_datetime)
    end
  end

  @doc """
  Returns an `{hours, minutes, seconds}` tuple for a given float
  number of hours since midnight.

  ### Arguments

  * `time_of_day` is a float number of hours since midnight.

  ### Returns

  * A `{hour, minute, second}` tuple. Fractional seconds are
    truncated.

  ### Examples

      iex> Astro.Time.hours_to_hms(0.0)
      {0, 0, 0}

      iex> Astro.Time.hours_to_hms(23.999)
      {23, 59, 56}

      iex> Astro.Time.hours_to_hms(15.456)
      {15, 27, 21}

  """
  @spec hours_to_hms(hours()) :: hms()
  def hours_to_hms(time_of_day) when is_float(time_of_day) do
    hours = trunc(time_of_day)
    minutes = (time_of_day - hours) * @minutes_per_hour
    seconds = (minutes - trunc(minutes)) * @seconds_per_minute

    {hours, trunc(minutes), trunc(seconds)}
  end

  @doc """
  Returns the number of days for a given number of hours.

  ### Arguments

  * `hours` is a number of hours.

  ### Returns

  * The equivalent number of days as a `float`.

  ### Examples

      iex> Astro.Time.hours_to_days(48)
      2.0

      iex> Astro.Time.hours_to_days(6)
      0.25

  """
  @spec hours_to_days(hours()) :: days()
  def hours_to_days(hours) do
    hours / @hours_per_day
  end

  @doc """
  Returns an `{hours, minutes, seconds}` tuple for a given number
  of seconds since midnight.

  ### Arguments

  * `time_of_day` is a number of seconds since midnight.

  ### Returns

  * A `{hour, minute, second}` tuple. Fractional seconds are
    truncated.

  ### Examples

      iex> Astro.Time.seconds_to_hms(0.0)
      {0, 0, 0}

      iex> Astro.Time.seconds_to_hms(3214)
      {0, 53, 34}

      iex> Astro.Time.seconds_to_hms(10_000)
      {2, 46, 39}

  """
  @spec seconds_to_hms(fraction_of_day()) :: hms()
  def seconds_to_hms(time_of_day) when is_number(time_of_day) do
    (time_of_day / @seconds_per_minute / @minutes_per_hour)
    |> hours_to_hms()
  end

  @doc """
  Returns a UTC datetime by combining a date with a float number
  of minutes since midnight.

  ### Arguments

  * `minutes` is a float number of minutes since midnight (UTC).

  * `date` is any `t:Calendar.date/0`. A date in a calendar other
    than `Calendar.ISO` is converted to its ISO date first.

  ### Returns

  * `{:ok, datetime}` — a `t:DateTime.t/0` in UTC.

  * `{:error, :invalid_date}` if `date` is not a valid date in its
    calendar.

  * `{:error, :incompatible_calendars}` if its calendar cannot be
    converted to `Calendar.ISO`.

  * `{:error, :invalid_time}` if `minutes` is not a number.

  ### Examples

      iex> Astro.Time.date_time_from_date_and_minutes(720.0, ~D[2024-06-21])
      {:ok, ~U[2024-06-21 12:00:00Z]}

      iex> Astro.Time.date_time_from_date_and_minutes(720.0, %{calendar: Calendar.ISO, year: 2024, month: 2, day: 30})
      {:error, :invalid_date}

  """
  @spec date_time_from_date_and_minutes(minutes(), Calendar.date()) ::
          {:ok, DateTime.t()} | {:error, :invalid_date | :incompatible_calendars | :invalid_time}
  def date_time_from_date_and_minutes(minutes, date) when is_number(minutes) do
    with {:ok, iso_date} <- iso_date(date) do
      # The arithmetic is on the UTC timeline, so `Calendar.UTCOnlyTimeZoneDatabase`
      # is passed rather than the configured database: `DateTime.add/4` resolves
      # the result zone even for `Etc/UTC`, and a configured database (e.g. Tzdata)
      # can return `:time_zone_not_found` for dates outside its range — for
      # instance ancient era boundaries computed at compile time. `DateTime.new!/3`
      # builds an `Etc/UTC` date time without consulting any database.
      {:ok,
       iso_date
       |> DateTime.new!(~T[00:00:00], @utc_zone)
       |> DateTime.add(
         trunc(minutes * @seconds_per_minute),
         :second,
         Calendar.UTCOnlyTimeZoneDatabase
       )}
    end
  end

  def date_time_from_date_and_minutes(_minutes, _date) do
    {:error, :invalid_time}
  end

  @doc false
  # The ISO date of a date in any calendar, as `{:ok, date}`, or an error
  # when its parts are not a date in its calendar or the calendar does not
  # convert to ISO.
  @spec iso_date(term()) :: {:ok, Date.t()} | {:error, :invalid_date | :incompatible_calendars}
  def iso_date(%{year: year, month: month, day: day, calendar: calendar})
      when is_integer(year) and is_integer(month) and is_integer(day) and is_atom(calendar) do
    if Code.ensure_loaded?(calendar) and function_exported?(calendar, :valid_date?, 3) do
      with {:ok, date} <- Elixir.Date.new(year, month, day, calendar) do
        Elixir.Date.convert(date, Calendar.ISO)
      end
    else
      {:error, :invalid_date}
    end
  end

  def iso_date(_date) do
    {:error, :invalid_date}
  end

  @doc """
  Returns the Local Mean Time offset in seconds for a given location and time zone.

  The offset is the difference between Local Mean Time at the given
  longitude and Standard Time in effect for the given time zone.
  Local Mean Time is the solar time at a specific longitude, while
  Standard Time is the civil time for the time zone.

  ### Arguments

  * `location` is a `Geo.PointZ` struct with `{longitude, latitude, altitude}`
    coordinates.

  * `gregorian_seconds` is the number of seconds since the Gregorian
    epoch (0000-01-01 00:00:00).

  * `time_zone` is a time zone name string (e.g. `"Etc/UTC"`).

  ### Returns

  * A `float` representing the offset in seconds between Local Mean Time
    and Standard Time.

  ### Examples

      iex> location = %Geo.PointZ{coordinates: {0.0, 51.5, 0.0}}
      iex> gregorian_seconds = 63_871_632_000
      iex> Astro.Time.local_mean_time_offset(location, gregorian_seconds, "Etc/UTC")
      0.0

  """
  def local_mean_time_offset(%Geo.PointZ{} = location, gregorian_seconds, time_zone) do
    %Geo.PointZ{coordinates: {longitude, _, _}} = location
    local_mean_time = longitude * @minutes_per_degree * @seconds_per_minute

    case offset_for_zone(gregorian_seconds, time_zone) do
      {:ok, offset} -> local_mean_time - offset * seconds_per_day()
      {:error, reason} -> raise ArgumentError, inspect(reason)
    end
  end

  @doc """
  Returns the time zone offset as a fraction of a day for a given
  instant and time zone.

  ### Arguments

  * `gregorian_seconds` is the number of seconds since the Gregorian
    epoch (0000-01-01 00:00:00).

  * `time_zone` is a time zone name string (e.g. `"Europe/London"`).

  * `time_zone_database` is the time zone database module (defaults
    to `Calendar.get_time_zone_database()`).

  ### Returns

  * The total offset (UTC offset + DST) as a fraction of a day
    (float).

  * `:ambiguous_time` if the instant falls in a DST overlap.

  * `:no_such_time_or_zone` if the zone is unknown or the instant
    falls in a DST gap.

  ### Examples

      iex> t = Date.to_gregorian_days(~D[2021-08-01]) * (60 * 60 * 24)
      iex> Astro.Time.offset_for_zone(t, "Europe/London")
      {:ok, 0.041666666666666664}

  """
  @spec offset_for_zone(moment(), zone_name()) ::
          {:ok, fraction_of_day()} | {:error, atom()}

  def offset_for_zone(
        gregorian_seconds,
        time_zone,
        time_zone_database \\ Calendar.get_time_zone_database()
      )
      when is_number(gregorian_seconds) and is_binary(time_zone) do
    case periods_for_time(time_zone, gregorian_seconds, time_zone_database) do
      [period] ->
        {:ok, (period.utc_offset + period.std_offset) / @seconds_per_day}

      [_period_a | _period_b] ->
        {:error, :ambiguous_time}

      [] ->
        {:error, :no_such_time_in_zone}

      other ->
        other
    end
  end

  @doc """
  Returns a `DateTime` shifted to the requested time zone.

  Converts a UTC `DateTime` to the time zone specified in `options`.
  When the time zone is `:utc`, the datetime is returned unchanged.
  When `:default`, the time zone is resolved from the location using
  `TzWorld` (or a custom `:time_zone_resolver`). When a time zone
  name string is given, the datetime is shifted to that zone.

  ### Arguments

  * `utc_event_time` is a UTC `DateTime`.

  * `location` is a `Geo.PointZ` struct with `{longitude, latitude, altitude}`
    coordinates. Used only when `:time_zone` is `:default`.

  * `options` is a map of options.

  ### Options

  * `:time_zone` is `:utc`, `:default`, or a time zone name.

  * `:time_zone_database` is the time zone database module, such as
    `Tz.TimeZoneDatabase`.

  * `:time_zone_resolver` is an optional 1-arity function that receives a
    `%Geo.Point{}` and returns `{:ok, time_zone_name}`, for custom time
    zone resolution.

  ### Returns

  * `{:ok, datetime}` where `datetime` is in the requested time zone.

  * `{:error, reason}` if the time zone cannot be resolved or shifted.

  ### Examples

      iex> utc = ~U[2024-06-21 12:00:00Z]
      iex> location = %Geo.PointZ{coordinates: {0.0, 51.5, 0.0}}
      iex> options = %{time_zone: :utc, time_zone_database: Tz.TimeZoneDatabase}
      iex> Astro.Time.date_time_in_requested_zone(utc, location, options)
      {:ok, ~U[2024-06-21 12:00:00Z]}

  """
  def date_time_in_requested_zone(utc_event_time, location, options) do
    %{time_zone_database: time_zone_database} = options

    case Map.fetch!(options, :time_zone) do
      :utc ->
        {:ok, utc_event_time}

      :default ->
        with {:ok, time_zone} <- timezone_at(location, options[:time_zone_resolver]) do
          shift_zone(utc_event_time, time_zone, time_zone_database)
        end

      time_zone when is_binary(time_zone) ->
        shift_zone(utc_event_time, time_zone, time_zone_database)
    end
  end

  @doc false
  # Shifts a UTC date time to a time zone found in a time zone database,
  # `:configured` meaning the configured one. A database that is not a
  # `Calendar.TimeZoneDatabase` is an error rather than an exception.
  def shift_zone(utc_date_time, time_zone, :configured) do
    shift_zone(utc_date_time, time_zone, Calendar.get_time_zone_database())
  end

  def shift_zone(utc_date_time, time_zone, time_zone_database) do
    if time_zone_database?(time_zone_database) do
      DateTime.shift_zone(utc_date_time, time_zone, time_zone_database)
    else
      {:error, :invalid_time_zone_database}
    end
  end

  defp time_zone_database?(module) do
    is_atom(module) and Code.ensure_loaded?(module) and
      function_exported?(module, :time_zone_period_from_utc_iso_days, 2)
  end

  @doc false
  def timezone_at(%Geo.PointZ{} = location, nil) do
    location = %Geo.Point{coordinates: Tuple.delete_at(location.coordinates, 2)}
    tz_world_timezone_at(location)
  end

  def timezone_at(%Geo.PointZ{} = location, time_zone_resolver)
      when is_function(time_zone_resolver, 1) do
    location = %Geo.Point{coordinates: Tuple.delete_at(location.coordinates, 2)}

    location
    |> time_zone_resolver.()
    |> resolved_time_zone()
  end

  def timezone_at(%Geo.PointZ{} = _location, _time_zone_resolver) do
    {:error, :invalid_time_zone_resolver}
  end

  # A resolver returns `{:ok, time_zone_name}` or `{:error, reason}`;
  # anything else means it could not resolve the location.
  defp resolved_time_zone({:ok, time_zone} = result) when is_binary(time_zone) do
    result
  end

  defp resolved_time_zone({:error, reason} = result) when is_atom(reason) do
    result
  end

  defp resolved_time_zone(_other) do
    {:error, :time_zone_not_resolved}
  end

  # Resolves a time zone name for a point via `TzWorld`, translating
  # tz_world's internal errors into Astro's error vocabulary.
  @doc false
  if Code.ensure_loaded?(TzWorld) do
    def tz_world_timezone_at(%Geo.Point{} = point) do
      case running_tz_world_backend() do
        nil ->
          {:error, :tz_world_backend_not_running}

        backend ->
          point
          |> TzWorld.timezone_at(backend)
          |> map_tz_world_result()
      end
    end

    # The backend `TzWorld.timezone_at/1` would choose: the configured
    # default, then tz_world's own order of precedence. It is found here
    # because `TzWorld.timezone_at/1` raises when none is running.
    defp running_tz_world_backend do
      [Application.get_env(:tz_world, :default_backend) | tz_world_backends()]
      |> Enum.reject(&is_nil/1)
      |> Enum.find(&Process.whereis/1)
    end

    # tz_world's backends, in its own order of precedence. A function rather
    # than a module attribute, which would be unused, and warn, in a project
    # without tz_world.
    defp tz_world_backends do
      [
        TzWorld.Backend.SpatialIndex,
        TzWorld.Backend.EtsWithIndexCache,
        TzWorld.Backend.DetsWithIndexCache
      ]
    end
  else
    def tz_world_timezone_at(%Geo.Point{} = _point) do
      {:error, :time_zone_not_resolved}
    end
  end

  # tz_world returns the bare POSIX `:enoent` when it is installed but its
  # time zone data has never been downloaded. It is reported as a distinct
  # error so that it is not mistaken for a missing ephemeris; running
  # `mix tz_world.update` installs the data. Every other result passes
  # through untouched, including `:time_zone_not_found`, which legitimately
  # means the point lies outside any time zone rather than that data is
  # missing.
  @doc false
  def map_tz_world_result({:error, :enoent}), do: {:error, :tz_world_data_not_installed}
  def map_tz_world_result(result), do: result

  # ── Unified ΔT computation ────────────────────────────────────────────────

  @doc """
  Returns ΔT (TT − UTC) in seconds for the given decimal year.

  ΔT is the difference between Terrestrial Time (TT), the uniform time
  in which the Sun's and the Moon's positions are computed, and
  Universal Time, which follows the Earth's rotation. Tidal friction
  slows the Earth, so ΔT grows roughly as the square of the time from
  the present, with fluctuations over decades from the Earth's core.

  It comes from three sources:

  * **Before 1972** — the polynomials of Espenak and Meeus, fitted to
    the historical values of Morrison and Stephenson (2004) from
    ancient eclipses and, since 1600, lunar occultations, with the
    long-term parabola `−20 + 32u²` (`u` in centuries from 1820)
    before −500. This is the model NASA's eclipse catalogues use.

  * **1972–2025** — values observed by the IERS, one for each
    1 January, interpolated linearly.

  * **After 2025** — a cubic that starts from the last observed value
    and its rate over the preceding five years and joins the long-term
    parabola at 2150, which it follows after.

  ### Arguments

  * `year` is a decimal year, such as 2024.5 for mid-2024.

  ### Returns

  * ΔT in seconds as a `float`.

  ### Accuracy

  NASA estimates the uncertainty of ΔT as 0.1 s at 1900, 5 s at 1700,
  54 s at 1000, 265 s at the year 0 and 3,732 s at −2000; and, into the
  future, 612 s at 2500 and 1,885 s at 3000. The
  [accuracy guide](accuracy.md) gives the details.

  ### Examples

      iex> Astro.Time.delta_t(2000.0)
      63.83

      iex> Float.round(Astro.Time.delta_t(2024.5), 2)
      69.24

      iex> round(Astro.Time.delta_t(1000.0))
      1574

  ### Reference

  * Fred Espenak and Jean Meeus, [Polynomial Expressions for Delta
    T](https://eclipse.gsfc.nasa.gov/SEhelp/deltatpoly2004.html), NASA.

  * Leslie Morrison and F. Richard Stephenson, Historical Values of
    the Earth's Clock Error ΔT and the Calculation of Eclipses,
    *Journal for the History of Astronomy* 35 (2004).

  * F. Richard Stephenson, Leslie Morrison and Catherine Hohenkerk,
    [Measurement of the Earth's rotation: 720 BC to AD 2015](https://doi.org/10.1098/rspa.2016.0404),
    *Proceedings of the Royal Society A* 472 (2016), 20160404.

  """
  @spec delta_t(float()) :: float()
  def delta_t(year) when is_number(year) do
    cond do
      year > @iers_last_year -> projected_delta_t(year)
      year >= @iers_first_year -> iers_delta_t(year)
      true -> historical_delta_t(year)
    end
  end

  # IERS annual interpolation
  defp iers_delta_t(year) do
    y0 = trunc(year)
    y1 = y0 + 1
    frac = year - y0

    v0 = @iers_delta_t_table[y0] || @iers_delta_t_table[@iers_first_year]
    v1 = @iers_delta_t_table[y1] || @iers_delta_t_table[@iers_last_year]
    v0 + frac * (v1 - v0)
  end

  # The polynomials of Espenak and Meeus for each era before 1972, as NASA
  # publishes them (https://eclipse.gsfc.nasa.gov/SEhelp/deltatpoly2004.html).
  defp historical_delta_t(year) when year < -500 do
    long_term_delta_t(year)
  end

  defp historical_delta_t(year) when year < 500 do
    Math.poly(year / 100, [
      10_583.6,
      -1014.41,
      33.78311,
      -5.952053,
      -0.1798452,
      0.022174192,
      0.0090316521
    ])
  end

  defp historical_delta_t(year) when year < 1600 do
    Math.poly((year - 1000) / 100, [
      1574.2,
      -556.01,
      71.23472,
      0.319781,
      -0.8503463,
      -0.005050998,
      0.0083572073
    ])
  end

  defp historical_delta_t(year) when year < 1700 do
    Math.poly(year - 1600, [120.0, -0.9808, -0.01532, 1 / 7129])
  end

  defp historical_delta_t(year) when year < 1800 do
    Math.poly(year - 1700, [8.83, 0.1603, -0.0059285, 0.00013336, -1 / 1_174_000])
  end

  defp historical_delta_t(year) when year < 1860 do
    Math.poly(year - 1800, [
      13.72,
      -0.332447,
      0.0068612,
      0.0041116,
      -0.00037436,
      0.0000121272,
      -0.0000001699,
      0.000000000875
    ])
  end

  defp historical_delta_t(year) when year < 1900 do
    Math.poly(year - 1860, [7.62, 0.5737, -0.251754, 0.01680668, -0.0004473624, 1 / 233_174])
  end

  defp historical_delta_t(year) when year < 1920 do
    Math.poly(year - 1900, [-2.79, 1.494119, -0.0598939, 0.0061966, -0.000197])
  end

  defp historical_delta_t(year) when year < 1941 do
    Math.poly(year - 1920, [21.20, 0.84493, -0.076100, 0.0020936])
  end

  defp historical_delta_t(year) when year < 1961 do
    Math.poly(year - 1950, [29.07, 0.407, -1 / 233, 1 / 2547])
  end

  defp historical_delta_t(year) do
    Math.poly(year - 1975, [45.45, 1.067, -1 / 260, -1 / 718])
  end

  # A cubic Hermite curve from the last IERS value, at its recent rate, to
  # the long-term parabola and its slope at the join year; the parabola
  # after that.
  defp projected_delta_t(year) when year >= @long_term_join_year do
    long_term_delta_t(year)
  end

  defp projected_delta_t(year) do
    span = @long_term_join_year - @iers_last_year
    t = (year - @iers_last_year) / span

    start_value = @iers_delta_t_table[@iers_last_year] * (2 * t * t * t - 3 * t * t + 1)
    start_slope = span * @iers_recent_rate * (t * t * t - 2 * t * t + t)
    end_value = long_term_delta_t(@long_term_join_year) * (3 * t * t - 2 * t * t * t)
    end_slope = span * long_term_delta_t_rate(@long_term_join_year) * (t * t * t - t * t)

    start_value + start_slope + end_value + end_slope
  end

  # The long-term parabola of Morrison and Stephenson (2004), and its
  # rate in seconds a year.
  defp long_term_delta_t(year) do
    centuries = (year - 1820) / 100
    -20 + 32 * centuries * centuries
  end

  defp long_term_delta_t_rate(year) do
    64 * (year - 1820) / 10_000
  end

  # ── Dynamical time / moment conversions ──────────────────────────────────────

  # J2000.0 Julian date (TT): 2000-01-01 12:00:00 TT
  @doc false
  def jd_j2000, do: @jd_j2000

  @doc """
  Returns dynamical time (TDB seconds past J2000.0) for a given
  UTC moment.

  Applies a date-dependent ΔT via `delta_t/1` to convert the UTC
  moment to TDB, the time scale expected by the JPL SPK ephemeris
  kernel.

  ### Arguments

  * `moment` is a `t:moment/0` in UTC: Gregorian days since
    0000-01-01, an integer for midnight.

  ### Returns

  * Dynamical time as a `float` (TDB seconds past J2000.0).

  ### Examples

      iex> t = Astro.Time.date_time_to_moment(~U[2000-01-01 12:00:00Z])
      iex> dt = Astro.Time.dynamical_time_from_moment(t)
      iex> Float.round(dt, 1)
      63.8

  """
  @spec dynamical_time_from_moment(moment()) :: float()
  def dynamical_time_from_moment(moment) do
    jd_utc = moment + @jd_gregorian_epoch
    year = jd_to_decimal_year(jd_utc)
    dt = delta_t(year)
    jd_tt = jd_utc + dt / @seconds_per_day
    (jd_tt - @jd_j2000) * @seconds_per_day
  end

  @doc """
  Returns a UTC moment for a given dynamical time (TDB seconds past
  J2000.0).

  This is the inverse of `dynamical_time_from_moment/1`. Subtracts a
  date-dependent ΔT to recover the UTC moment.

  ### Arguments

  * `dynamical_time` is TDB seconds past J2000.0 (float).

  ### Returns

  * A moment (float Gregorian days since 0000-01-01) in UTC.

  ### Examples

      iex> t = Astro.Time.date_time_to_moment(~U[2000-01-01 12:00:00Z])
      iex> dt = Astro.Time.dynamical_time_from_moment(t)
      iex> round_trip = Astro.Time.dynamical_time_to_moment(dt)
      iex> Float.round(abs(round_trip - t) * 86400, 3)
      0.0

  """
  @spec dynamical_time_to_moment(float()) :: float()
  def dynamical_time_to_moment(dynamical_time) do
    jd_tt = dynamical_time / @seconds_per_day + @jd_j2000
    year = jd_to_decimal_year(jd_tt)
    dt = delta_t(year)
    jd_utc = jd_tt - dt / @seconds_per_day
    jd_utc - @jd_gregorian_epoch
  end

  @doc """
  Returns Julian centuries from J2000.0 for a given dynamical time.

  A pure arithmetic conversion: divides TDB seconds by the number
  of seconds in a Julian century (36525 × 86400).

  ### Arguments

  * `dynamical_time` is TDB seconds past J2000.0 (float).

  ### Returns

  * Julian centuries from J2000.0 as a `float`.

  ### Examples

      iex> Astro.Time.julian_centuries_from_dynamical_time(0.0)
      0.0

      iex> Astro.Time.julian_centuries_from_dynamical_time(36525.0 * 86400.0)
      1.0

  """
  @spec julian_centuries_from_dynamical_time(float()) :: float()
  def julian_centuries_from_dynamical_time(dynamical_time) do
    dynamical_time / (@seconds_per_day * 36_525.0)
  end

  # Converts a Julian Date to a decimal year (approximate, for ΔT lookup).
  defp jd_to_decimal_year(jd) do
    2000.0 + (jd - @jd_j2000) / 365.25
  end

  @doc """
  Returns a UTC `DateTime` for a given moment.

  A moment is by definition in the UTC timezone, so the returned
  `DateTime` always has `time_zone: "Etc/UTC"`. Microsecond
  precision is preserved.

  ### Arguments

  * `moment` is a float representation of a UTC datetime where
    the integer part is the number of Gregorian days since
    0000-01-01 and the fractional part is the fraction of a day
    since midnight.

  ### Returns

  * `{:ok, datetime}` — a `t:DateTime.t/0` in UTC with
    microsecond precision, for any moment including those before
    0000-01-01.

  ### Examples

      iex> Astro.Time.date_time_from_moment(740047.5)
      {:ok, ~U[2026-03-07 12:00:00.000000Z]}

      iex> Astro.Time.date_time_from_moment(-0.25)
      {:ok, ~U[-0001-12-31 18:00:00.000000Z]}

      iex> Astro.Time.date_time_from_moment(740047.0)
      {:ok, ~U[2026-03-07 00:00:00.000000Z]}

      iex> Astro.Time.date_time_from_moment(740047.999999)
      {:ok, ~U[2026-03-07 23:59:59.913599Z]}

  """
  @spec date_time_from_moment(moment()) :: {:ok, DateTime.t()}

  def date_time_from_moment(t) do
    # Floored, not truncated: the day of a negative moment is the one before,
    # so the fraction of the day left over is never negative and the time of
    # day below is always a valid one.
    days = floor(t)
    frac_us = round((t - days) * @seconds_per_day * 1_000_000)

    # Handle rounding that pushes past midnight
    us_per_day = 86_400_000_000

    {days, frac_us} =
      if frac_us >= us_per_day, do: {days + 1, frac_us - us_per_day}, else: {days, frac_us}

    total_seconds = div(frac_us, 1_000_000)
    microseconds = rem(frac_us, 1_000_000)
    hours = div(total_seconds, 3600)
    minutes = div(rem(total_seconds, 3600), 60)
    seconds = rem(total_seconds, 60)

    date = Elixir.Date.from_gregorian_days(days)

    date.year
    |> NaiveDateTime.new!(date.month, date.day, hours, minutes, seconds, {microseconds, 6})
    |> date_time_in_utc()
  end

  @doc """
  Returns a moment for a given date or datetime.

  A moment is a float where the integer part is the number of Gregorian
  days since 0000-01-01 and the fractional part is the fraction of a day
  since midnight. Moments are always in UTC.

  When given a `DateTime`, it is first shifted to UTC before conversion.
  When given a `Date`, returns the integer Gregorian day number
  (midnight UTC).

  ### Arguments

  * `date_or_datetime` is any `t:Calendar.date/0` or
    `t:Calendar.datetime/0`.

  ### Returns

  * A moment as a `float` (or integer for `Date` inputs).

  ### Examples

      iex> Astro.Time.date_time_to_moment(~U[2026-03-07 12:00:00Z])
      740047.5

      iex> Astro.Time.date_time_to_moment(~D[2026-03-07])
      740047

  """
  @spec date_time_to_moment(Calendar.date() | Calendar.datetime()) :: moment()

  def date_time_to_moment(unquote(Guards.datetime()) = date_time) do
    utc_dt = DateTime.shift_zone!(date_time, "Etc/UTC")
    %{year: year, month: month, day: day, hour: hour} = utc_dt
    %{minute: minute, second: second, microsecond: microsecond} = utc_dt

    {days, {numerator, denominator}} =
      calendar.naive_datetime_to_iso_days(year, month, day, hour, minute, second, microsecond)

    days + numerator / denominator
  end

  def date_time_to_moment(unquote(Guards.date()) = date) do
    {days, {_numerator, _denominator}} =
      calendar.naive_datetime_to_iso_days(date.year, date.month, date.day, 0, 0, 0, {0, 0})

    days
  end

  @doc false
  # The moment of a date, naive date time or date time, or
  # `{:error, :invalid_date}` when the value is not one that is valid in
  # its own calendar.
  @spec checked_moment(term()) :: {:ok, moment()} | {:error, :invalid_date}
  def checked_moment(date_or_date_time) do
    if valid_date_or_date_time?(date_or_date_time) do
      {:ok, date_time_to_moment(date_or_date_time)}
    else
      {:error, :invalid_date}
    end
  end

  defp valid_date_or_date_time?(%{year: year, month: month, day: day, calendar: calendar} = value)
       when is_integer(year) and is_integer(month) and is_integer(day) and is_atom(calendar) do
    calendar_module?(calendar) and calendar.valid_date?(year, month, day) and
      valid_time_of_day?(value, calendar) and valid_zone?(value)
  end

  defp valid_date_or_date_time?(_value) do
    false
  end

  defp calendar_module?(calendar) do
    Code.ensure_loaded?(calendar) and function_exported?(calendar, :valid_date?, 3) and
      function_exported?(calendar, :valid_time?, 4) and
      function_exported?(calendar, :naive_datetime_to_iso_days, 7)
  end

  defp valid_time_of_day?(
         %{hour: hour, minute: minute, second: second, microsecond: {microsecond, precision}},
         calendar
       )
       when is_integer(hour) and is_integer(minute) and is_integer(second) and
              is_integer(microsecond) and is_integer(precision) do
    calendar.valid_time?(hour, minute, second, {microsecond, precision})
  end

  defp valid_time_of_day?(%{hour: _hour}, _calendar) do
    false
  end

  defp valid_time_of_day?(_date, _calendar) do
    true
  end

  # A value carrying a time zone is shifted to UTC with `DateTime`, so it
  # must be a `DateTime`.
  defp valid_zone?(%DateTime{}) do
    true
  end

  defp valid_zone?(%{time_zone: _time_zone}) do
    false
  end

  defp valid_zone?(_value) do
    true
  end

  defp periods_for_time(time_zone, gregorian_seconds, time_zone_database) do
    {:ok, date_time} = date_time_from_moment(gregorian_seconds / @seconds_per_day)

    case time_zone_database.time_zone_periods_from_wall_datetime(date_time, time_zone) do
      {:ok, zone} -> [zone]
      other -> other
    end
  end

  # UTC has no gaps or overlaps and `DateTime.from_naive!/2` builds an
  # `Etc/UTC` date time without consulting a time zone database, so a naive
  # date time always converts.
  defp date_time_in_utc(naive_datetime) do
    {:ok, DateTime.from_naive!(naive_datetime, @utc_zone)}
  end
end
