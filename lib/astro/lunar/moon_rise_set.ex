defmodule Astro.Lunar.MoonRiseSet do
  @moduledoc """
  Computes moonrise and moonset times using the JPL DE440s ephemeris and a
  fully topocentric bisection algorithm.

  This module is the implementation behind `Astro.moonrise/3` and
  `Astro.moonset/3`.

  ## Algorithm

  The classical Meeus Ch.15 three-point geocentric iteration handles
  parallax-in-altitude via the `h0 = 0.7275π − 0.5667°` formula but
  ignores the right-ascension component of lunar parallax (~47 arcmin at
  the horizon for mid-latitudes). This produces a systematic 2–3 minute
  error because the apparent Moon is displaced in RA from the geocentric
  position by the observer's parallax.

  This module removes that error entirely by abandoning the interpolation
  framework. Instead:

  1. **Coarse scan** — the local day is sampled at 24-minute intervals.
     At each sample the instantaneous topocentric apparent altitude is
     evaluated directly from the JPL DE440s ephemeris. Adjacent samples
     with opposite sign identify a rise or set event bracketed to within
     one scan step.

  2. **Binary search** — the bracket is bisected until its width falls
     below 0.01 seconds. Each probe evaluates one ephemeris position,
     one Meeus Ch.40 topocentric correction, and one refraction offset
     — no derivatives, no interpolation error.

  The event condition matches the USNO / timeanddate.com standard: the
  topocentric geometric altitude of the Moon's centre equals
  `−(34′/60° + semi_diameter)`, where 34′ is a fixed standard-atmosphere
  refraction constant. This is equivalent to the USNO's published condition
  `zd_centre = 90.5666° + angular_radius − horizontal_parallax`, once the
  horizontal parallax is absorbed by computing the topocentric position
  directly via Meeus Ch.40.

  Unlike the Sun (whose parallax is only ~8.7″), the Moon's parallax can
  reach ~61′ — comparable to its own angular diameter. This makes the
  topocentric correction essential for accurate moonrise/moonset times.

  ## Accuracy

  ### Comparison with timeanddate.com

  Expected agreement with [timeanddate.com](https://www.timeanddate.com)
  to within their 1-minute display resolution for locations with a flat
  mathematical horizon. The test suite validates 70 cases across four
  cities (New York, London, Sydney, Tokyo) against USNO reference data
  with a ±1 minute tolerance.

  ### Comparison with Skyfield

  [Skyfield](https://rhodesmill.org/skyfield/) is a high-accuracy Python
  astronomy library that also uses JPL ephemerides for lunar position and
  a numerical root-finding approach. The two implementations share the
  same underlying positional data source and a similar solver strategy.
  Every 7th day from 1950 to 2050 at twelve places, they agree to 0.14
  seconds on average, and to within 1.1 seconds below 60° of latitude
  and 2.2 seconds above it; the largest differences are in
  2050, where the two libraries' predictions of ΔT differ by 17 seconds,
  and the Moon moves about half an arcsecond a second. Residual
  differences arise from:

  * Not the precession or the nutation, which are IAU 2006 and IAU 2000B
    in both. This module finds the nutation once for the scan of a
    search window and once for each bisected bracket, rather than for
    every sample: it changes by under 0.2″ over the window, and much less
    over a bracket, which leaves the result unchanged to 0.01 s.

  * Skyfield's refraction model optionally accounts for observer elevation
    and temperature/pressure, whereas this module uses the fixed 34′
    standard atmosphere constant.

  * Skyfield computes a fully rigorous topocentric position using the ITRS
    to GCRS transformation, while this module uses the Meeus Ch.40
    approximation. The difference is negligible (< 0.01″) for the Moon.

  ### Comparison with NOAA / Meeus Ch.15

  The Meeus Ch.15 algorithm (as used by many online calculators) differs
  from this module in two significant ways:

  * **Geocentric vs topocentric RA** — Meeus Ch.15 applies a parallax
    correction only to altitude, not to right ascension. This ignores the
    RA component of lunar parallax, which can shift the apparent moonrise/
    moonset time by 2–3 minutes at mid-latitudes.
  * **Interpolation vs direct evaluation** — Meeus Ch.15 interpolates the
    Moon's position from three daily tabular values, introducing
    interpolation error. This module evaluates the ephemeris directly at
    each bisection probe.

  For all three references the dominant error source is real-atmosphere
  refraction variation (±2 arcmin ≈ ±10 s at the horizon), which none
  of these implementations model.

  ## Required setup

  The JPL DE440s ephemeris file must be present:

  * Download `de440s.bsp` from
    https://naif.jpl.nasa.gov/pub/naif/generic_kernels/spk/planets/de440s.bsp
    to the `priv` directory.

  """

  alias Astro.{Coordinates, Ephemeris, Lunar, Time}

  # WGS-84 geodetic → geocentric latitude conversion factor.
  @geodetic_factor 0.99664719

  # WGS-84 equatorial radius (km).
  @earth_equatorial_radius_km 6378.137

  # Moon mean radius (IAU 2015), km.
  @moon_radius_km 1737.4

  # Coarse scan step (seconds). Must be shorter than the minimum possible
  # duration of any lunar appearance above the horizon (always ≥ 6 h).
  @scan_step_s 1_440

  # Event condition matching the USNO / timeanddate.com standard
  # (see [RST_defs](https://aa.usno.navy.mil/faq/docs/RST_defs.php)):
  #   geometric zenith distance of centre = 90° + refraction + semi_diam − h_parallax
  # In topocentric geometric altitude this reduces to:
  #   alt_geom = −(refraction + semi_diam)
  # where the horizontal parallax has already been absorbed by computing the
  # topocentric position directly via Ch.40.
  #
  # Standard atmospheric refraction at the horizon (USNO convention: 34').
  @std_refraction_deg 34.0 / 60.0

  # The scan window is anchored to UTC midnight of the requested date rather
  # than to the observer's solar midnight (lng/360 × 86400 s).  The solar
  # midnight approach fails whenever the civil timezone diverges from the
  # observer's solar longitude — which includes DST transitions, politically
  # offset timezones (Spain, western China), and any location not near its
  # timezone's nominal meridian.  A window of −14 h to +38 h relative to UTC
  # midnight covers every civil day in every timezone (offsets range −12 to
  # +14).  The 52-hour span can contain at most three lunar rise or set events
  # (~24.8 h period); the correct one is identified by filtering on local date.
  # seconds before UTC midnight
  @scan_pre_window_s 14 * 3_600
  # total scan duration
  @scan_window_s 52 * 3_600

  # The largest `:utc_offset`, in seconds, whose local days the scan covers.
  @largest_utc_offset_seconds 14 * 3_600

  # Bisection precision target (seconds).  Sub-second precision is needed
  # for the Umm al-Qura calendar where moonset-sunset gaps can be < 10 s.
  @bisect_tol_s 0.01

  # Lagrange interpolation interval (seconds).
  # Using 2-hour intervals for the three-point quadratic gives much tighter
  # approximation than the classical Meeus Ch.15 daily tabulation.
  @lagrange_interval_s 7_200

  # Maximum bisection iterations (safety cap; 60 iterations spans 10^18 s).
  @bisect_max 60

  # ── Public API ───────────────────────────────────────────────────────────────

  @doc """
  Returns the moonrise time for a given location and date.

  Computes the moment when the upper limb of the Moon (or centre of disk
  if `:limb` is `:center`) appears to cross above the horizon, using
  lunar positions derived from the JPL DE440s ephemeris with full
  topocentric parallax correction.

  ### Arguments

  * `location` is a `{longitude, latitude}` tuple, a `t:Geo.Point.t/0`,
    or a `t:Geo.PointZ.t/0`. Longitude and latitude are in degrees
    (west/south negative). Observer elevation is taken from
    `Geo.PointZ` if provided; it affects the geocentric parallax factors
    (Meeus Ch.11).

  * `moment` is a moment (float Gregorian days since 0000-01-01)
    representing UTC midnight of the requested date. Use
    `Astro.Time.date_time_to_moment/1` to convert from a `Date` or
    `DateTime`.

  * `options` is a keyword list of options.

  ### Options

  * `:limb` is the part of the Moon's disk that defines the event.

    * `:upper`, the default, puts the upper limb on the apparent
      horizon, the USNO standard. The event threshold is
      `−(34′ refraction + semi-diameter)`.

    * `:center` puts the centre of the disk on the apparent horizon.
      The event threshold is `−34′` of refraction only.

  * `:interpolation` is how the Moon's position is evaluated while the
    event is bisected.

    * `:direct`, the default, evaluates the JPL ephemeris at every step.

    * `:lagrange` interpolates the geocentric position quadratically
      from three points, as Meeus Ch. 15 does.

  * `:time_zone` is the time zone of the returned date time: `:default`,
    the time zone of the location, which is the default; `:utc`; or a
    time zone name.

  * `:time_zone_database` is the module implementing the
    `Calendar.TimeZoneDatabase` behaviour. The default is the configured
    Elixir time zone database.

  * `:time_zone_resolver` is a 1-arity function that receives a
    `%Geo.Point{coordinates: {lng, lat}}` and returns
    `{:ok, time_zone_name}` or `{:error, reason}`. The default is
    `TzWorld.timezone_at/1` when `:tz_world` is a dependency.

  ### Returns

  * `{:ok, date_time}` where `date_time` is the moonrise in the requested
    time zone.

  * `{:error, :no_time}` if the Moon does not rise on that date at that
    location, as it can stay below the horizon for a whole day.

  * `{:error, :invalid_limb}` if `:limb` is not `:upper` or `:center`.

  * `{:error, :invalid_interpolation}` if `:interpolation` is not
    `:direct` or `:lagrange`.

  * `{:error, :time_zone_not_found}` if the requested time zone is
    unknown.

  * `{:error, :time_zone_not_resolved}` if no time zone can be resolved
    for the location, which happens when `:tz_world` is not a dependency
    and no `:time_zone_resolver` is given.

  * `{:error, :tz_world_data_not_installed}` if `:tz_world` is a
    dependency but its data has not been installed. Run
    `mix tz_world.update` to install it.

  * `{:error, :utc_only_time_zone_database}` if the moonrise is requested
    in a time zone other than UTC and no time zone database is
    configured.

  ### Examples

      iex> moment = Astro.Time.date_time_to_moment(~D[2026-03-01])
      iex> {:ok, moonrise} = Astro.Lunar.MoonRiseSet.moonrise({151.20666584, -33.8559799094}, moment, time_zone: :utc)
      iex> moonrise.hour
      7
      iex> moonrise.minute
      18

  """
  @spec moonrise(Astro.location(), number(), keyword()) ::
          {:ok, DateTime.t()} | {:error, atom()}
  def moonrise(location, moment, options \\ []) when is_number(moment) do
    moon_event(location, moment, :rise, options)
  end

  @doc """
  Returns the moonset time for a given location and date.

  Computes the moment when the upper limb of the Moon (or centre of disk
  if `:limb` is `:center`) appears to cross below the horizon, using
  lunar positions derived from the JPL DE440s ephemeris with full
  topocentric parallax correction.

  ### Arguments

  * `location` is a `{longitude, latitude}` tuple, a `t:Geo.Point.t/0`,
    or a `t:Geo.PointZ.t/0`. Longitude and latitude are in degrees
    (west/south negative). Observer elevation is taken from
    `Geo.PointZ` if provided; it affects the geocentric parallax factors
    (Meeus Ch.11).

  * `moment` is a moment (float Gregorian days since 0000-01-01)
    representing UTC midnight of the requested date. Use
    `Astro.Time.date_time_to_moment/1` to convert from a `Date` or
    `DateTime`.

  * `options` is a keyword list of options.

  ### Options

  * `:limb` is the part of the Moon's disk that defines the event.

    * `:upper`, the default, puts the upper limb on the apparent
      horizon, the USNO standard. The event threshold is
      `−(34′ refraction + semi-diameter)`.

    * `:center` puts the centre of the disk on the apparent horizon.
      The event threshold is `−34′` of refraction only.

  * `:interpolation` is how the Moon's position is evaluated while the
    event is bisected.

    * `:direct`, the default, evaluates the JPL ephemeris at every step.

    * `:lagrange` interpolates the geocentric position quadratically
      from three points, as Meeus Ch. 15 does.

  * `:time_zone` is the time zone of the returned date time: `:default`,
    the time zone of the location, which is the default; `:utc`; or a
    time zone name.

  * `:time_zone_database` is the module implementing the
    `Calendar.TimeZoneDatabase` behaviour. The default is the configured
    Elixir time zone database.

  * `:time_zone_resolver` is a 1-arity function that receives a
    `%Geo.Point{coordinates: {lng, lat}}` and returns
    `{:ok, time_zone_name}` or `{:error, reason}`. The default is
    `TzWorld.timezone_at/1` when `:tz_world` is a dependency.

  ### Returns

  * `{:ok, date_time}` where `date_time` is the moonset in the requested
    time zone.

  * `{:error, :no_time}` if the Moon does not set on that date at that
    location, as it can stay above the horizon for a whole day.

  * `{:error, :invalid_limb}` if `:limb` is not `:upper` or `:center`.

  * `{:error, :invalid_interpolation}` if `:interpolation` is not
    `:direct` or `:lagrange`.

  * `{:error, :time_zone_not_found}` if the requested time zone is
    unknown.

  * `{:error, :time_zone_not_resolved}` if no time zone can be resolved
    for the location, which happens when `:tz_world` is not a dependency
    and no `:time_zone_resolver` is given.

  * `{:error, :tz_world_data_not_installed}` if `:tz_world` is a
    dependency but its data has not been installed. Run
    `mix tz_world.update` to install it.

  * `{:error, :utc_only_time_zone_database}` if the moonset is requested
    in a time zone other than UTC and no time zone database is
    configured.

  ### Examples

      iex> moment = Astro.Time.date_time_to_moment(~D[2026-03-01])
      iex> {:ok, moonset} = Astro.Lunar.MoonRiseSet.moonset({151.20666584, -33.8559799094}, moment, time_zone: :utc)
      iex> moonset.hour
      17
      iex> moonset.minute
      59

  """
  @spec moonset(Astro.location(), number(), keyword()) ::
          {:ok, DateTime.t()} | {:error, atom()}
  def moonset(location, moment, options \\ []) when is_number(moment) do
    moon_event(location, moment, :set, options)
  end

  # ── Core ─────────────────────────────────────────────────────────────────────

  defp moon_event(location, moment, event, options) do
    %Geo.PointZ{coordinates: {lng, lat, elev_m}} = Astro.Location.normalize_location(location)

    date = Date.from_gregorian_days(trunc(moment))
    {rho_sin_phi, rho_cos_phi} = geocentric_observer(lat, elev_m)

    # Build the altitude function. When :interpolation is :lagrange, we use
    # three-point Lagrange quadratic interpolation of the Moon's geocentric
    # position (sampled at 0h TT for T-1, T, T+1) to approximate RA, Dec,
    # and distance at intermediate times. This reproduces the Meeus Ch.15
    # approach used by the USNO.
    interpolation = Keyword.get(options, :interpolation, :direct)

    # Limb definition:
    #   :upper (default) — upper limb on the apparent horizon (USNO standard)
    #   :center          — centre of disk on the apparent horizon (Skyfield convention)
    limb = Keyword.get(options, :limb, :upper)

    # Always use direct ephemeris for the coarse scan. The nutation is found
    # by the caller, once for a span of samples.
    direct_fn = fn dynamical_time, nutation ->
      topocentric_f(dynamical_time, nutation, lat, lng, rho_sin_phi, rho_cos_phi, limb)
    end

    dt_midnight = Time.dynamical_time_from_moment(moment)
    dt_start = dt_midnight - @scan_pre_window_s
    dt_end = dt_start + @scan_window_s

    with :ok <- validate_interpolation(interpolation),
         :ok <- validate_limb(limb),
         :ok <- validate_utc_offset(options) do
      find_moon_event(dt_start, dt_end, direct_fn, event, interpolation, limb, date, %{
        lat: lat,
        lng: lng,
        rho_sin_phi: rho_sin_phi,
        rho_cos_phi: rho_cos_phi,
        location: location,
        options: options
      })
    end
  end

  defp find_moon_event(dt_start, dt_end, direct_fn, event, interpolation, limb, date, context) do
    %{location: location, options: options} = context

    # The nutation changes by under 0.2″ over the window, so the scan, which
    # only looks for changes of sign, uses one value for all of it; each
    # bisection finds its own for its bracket, within 12 minutes of every
    # time it samples.
    scan_nutation = Coordinates.nutation((dt_start + dt_end) / 2.0)

    # The scan is lazy: the samples are taken in order and stop at the first
    # bracket whose event falls on `date`, the one an eager scan of the whole
    # window would also have chosen, so the samples after it, half the
    # window or more, are never computed.
    brackets =
      Stream.iterate(dt_start, &(&1 + @scan_step_s))
      |> Stream.take_while(&(&1 <= dt_end))
      |> Stream.map(fn dynamical_time ->
        {dynamical_time, direct_fn.(dynamical_time, scan_nutation)}
      end)
      |> Stream.chunk_every(2, 1, :discard)
      |> Stream.filter(fn [{_dt1, f1}, {_dt2, f2}] -> crossing?(event, f1, f2) end)

    # The zone for a fixed location is the same for every candidate bracket, so
    # it is resolved once, at the first bracket, rather than per bracket: a
    # tz_world lookup can cost more than the astronomy. It is not resolved when
    # there is no bracket, so a location with no event still reports
    # {:error, :no_time}.
    result =
      brackets
      |> with_time_zone(location, options)
      |> Enum.find_value(fn {[{dt_lo, _f_lo}, {dt_hi, _f_hi}], time_zone} ->
        bracket = {dt_lo, dt_hi, Coordinates.nutation((dt_lo + dt_hi) / 2.0)}
        alt_fn = refinement_fn(interpolation, bracket, direct_fn, limb, context)

        # Re-evaluate bracket endpoints with the chosen function
        dt_lo
        |> bisect_with_fn(alt_fn.(dt_lo), dt_hi, alt_fn.(dt_hi), alt_fn, @bisect_max)
        |> event_on_date(date, time_zone, options)
      end)

    result || {:error, :no_time}
  end

  # Pairs each bracket with the requested zone, resolved when the first
  # bracket is reached.
  defp with_time_zone(brackets, location, options) do
    Stream.transform(brackets, :unresolved, fn bracket, state ->
      time_zone =
        case state do
          :unresolved -> requested_time_zone(location, options)
          {:resolved, time_zone} -> time_zone
        end

      {[{bracket, time_zone}], {:resolved, time_zone}}
    end)
  end

  defp crossing?(:rise, f1, f2), do: f1 < 0.0 and f2 >= 0.0
  defp crossing?(:set, f1, f2), do: f1 > 0.0 and f2 <= 0.0

  # For Lagrange mode, an interpolator centred on the bracket midpoint is
  # used for the bisection refinement.
  defp refinement_fn(:direct, {_dt_lo, _dt_hi, nutation}, direct_fn, _limb, _context) do
    fn dynamical_time -> direct_fn.(dynamical_time, nutation) end
  end

  defp refinement_fn(:lagrange, {dt_lo, dt_hi, nutation}, _direct_fn, limb, context) do
    %{lat: lat, lng: lng, rho_sin_phi: rho_sin_phi, rho_cos_phi: rho_cos_phi} = context
    interp = build_lagrange_interpolator((dt_lo + dt_hi) / 2.0)
    observer = {lat, lng, rho_sin_phi, rho_cos_phi}

    fn dynamical_time ->
      lagrange_topocentric_f(dynamical_time, interp, nutation, observer, limb)
    end
  end

  # The event in the requested zone if it falls on `date`, `nil` if it falls
  # on a neighbouring day, or the error from either conversion.
  defp event_on_date(dt_event, date, time_zone, options) do
    with {:ok, utc_dt} <- Time.date_time_from_moment(Time.dynamical_time_to_moment(dt_event)),
         {:ok, local_dt} <- to_requested_zone(utc_dt, time_zone, options) do
      utc_dt
      |> event_date(local_dt, Keyword.get(options, :utc_offset))
      |> on_date(local_dt, date)
    end
  end

  # The date an event falls on: at `:utc_offset` seconds from UTC when the
  # option is given, and otherwise in the requested time zone.
  defp event_date(_utc_dt, local_dt, nil) do
    {local_dt.year, local_dt.month, local_dt.day}
  end

  defp event_date(utc_dt, _local_dt, utc_offset) do
    %{year: year, month: month, day: day} = DateTime.add(utc_dt, utc_offset, :second)
    {year, month, day}
  end

  defp on_date({year, month, day}, local_dt, %{year: year, month: month, day: day}) do
    {:ok, local_dt}
  end

  defp on_date(_event_date, _local_dt, _date) do
    nil
  end

  # A `:utc_offset` is whole seconds within the 14 hours either side of UTC
  # that the scan around a date covers.
  defp validate_utc_offset(options) do
    case Keyword.get(options, :utc_offset) do
      nil -> :ok
      seconds when is_integer(seconds) and abs(seconds) <= @largest_utc_offset_seconds -> :ok
      _other -> {:error, :invalid_utc_offset}
    end
  end

  # ── Altitude function ────────────────────────────────────────────────────────

  # f(dynamical_time) = apparent_topocentric_altitude(dynamical_time) + semi_diameter(dynamical_time)
  #
  # The event (rise/set) occurs when f = 0, i.e. when the apparent altitude
  # of the Moon's centre equals −semi_diameter (upper limb on apparent horizon).
  #
  # Positive f: Moon is above the horizon.
  # Negative f: Moon is below the horizon.
  # The scan matches on these values, so anything else is reported to the
  # caller rather than raising a `CaseClauseError` mid-scan.
  defp validate_interpolation(interpolation) when interpolation in [:direct, :lagrange], do: :ok
  defp validate_interpolation(_interpolation), do: {:error, :invalid_interpolation}

  defp validate_limb(limb) when limb in [:upper, :center], do: :ok
  defp validate_limb(_limb), do: {:error, :invalid_limb}

  defp topocentric_f(dynamical_time, nutation, lat, lng, rho_sin_phi, rho_cos_phi, limb) do
    {ra_geo, dec_geo, dist_km} = moon_position(dynamical_time, nutation)

    semi_diam = :math.asin(@moon_radius_km / dist_km) * 180.0 / :math.pi()

    parallax = Ephemeris.equatorial_horizontal_parallax(dist_km)
    sin_pi = :math.sin(to_rad(parallax))

    gast = Coordinates.gast(dynamical_time, nutation)
    h_geo = fmod(gast + lng - ra_geo, 360.0)
    h_geo = if h_geo > 180.0, do: h_geo - 360.0, else: h_geo

    # Δα (Meeus eq. 40.2)
    delta_alpha_rad =
      :math.atan2(
        -rho_cos_phi * sin_pi * sin_d(h_geo),
        cos_d(dec_geo) - rho_cos_phi * sin_pi * cos_d(h_geo)
      )

    # δ' (Meeus eq. 40.3)
    dec_topo_rad =
      :math.atan2(
        (sin_d(dec_geo) - rho_sin_phi * sin_pi) * :math.cos(delta_alpha_rad),
        cos_d(dec_geo) - rho_cos_phi * sin_pi * cos_d(h_geo)
      )

    h_topo = h_geo - delta_alpha_rad * 180.0 / :math.pi()

    sin_alt =
      sin_d(lat) * :math.sin(dec_topo_rad) +
        cos_d(lat) * :math.cos(dec_topo_rad) * cos_d(h_topo)

    alt_geom = :math.asin(sin_alt) * 180.0 / :math.pi()

    # Upper limb: moonset when upper edge touches apparent horizon
    #   f = alt_geom + semi_diam + refraction
    # Centre of disk: moonset when centre crosses apparent horizon
    #   f = alt_geom + refraction
    case limb do
      :upper -> alt_geom + semi_diam + @std_refraction_deg
      :center -> alt_geom + @std_refraction_deg
    end
  end

  # The Moon's geocentric right ascension and declination in degrees and its
  # distance in kilometres, from `Astro.Lunar`, which answers from the JPL
  # ephemeris or from the analytical series.
  defp moon_position(dynamical_time, nutation) do
    moment = Time.dynamical_time_to_moment(dynamical_time)
    {right_ascension, declination, distance_m} = Lunar.lunar_position(moment, nutation)
    {right_ascension, declination, distance_m / 1000.0}
  end

  # ── Lagrange interpolation ───────────────────────────────────────────────────

  # Build a Lagrange interpolator from 3 tabular positions.
  # The tabular points are spaced by @lagrange_interval_s seconds, centred
  # on the midpoint of the given bracket [dt_lo, dt_hi].
  defp build_lagrange_interpolator(dt_center) do
    dt0 = dt_center - @lagrange_interval_s
    dt2 = dt_center + @lagrange_interval_s

    {ra0, dec0, dist0} = moon_position(dt0, Coordinates.nutation(dt0))
    {ra1, dec1, dist1} = moon_position(dt_center, Coordinates.nutation(dt_center))
    {ra2, dec2, dist2} = moon_position(dt2, Coordinates.nutation(dt2))

    # Fix RA discontinuities near 0/360 boundary
    {ra0, ra1, ra2} = fix_ra_wrap(ra0, ra1, ra2)

    %{
      dt_center: dt_center,
      interval: @lagrange_interval_s * 1.0,
      ra: {ra0, ra1, ra2},
      dec: {dec0, dec1, dec2},
      dist: {dist0, dist1, dist2}
    }
  end

  defp fix_ra_wrap(ra0, ra1, ra2) do
    ra0 = if ra1 - ra0 > 180.0, do: ra0 + 360.0, else: ra0
    ra0 = if ra0 - ra1 > 180.0, do: ra0 - 360.0, else: ra0
    ra2 = if ra1 - ra2 > 180.0, do: ra2 + 360.0, else: ra2
    ra2 = if ra2 - ra1 > 180.0, do: ra2 - 360.0, else: ra2
    {ra0, ra1, ra2}
  end

  # Three-point Lagrange quadratic interpolation.
  # n is the interpolation parameter: n=0 at dt_center, n=±1 at the
  # adjacent tabular points. Meeus eq 3.3.
  defp lagrange_3pt(n, {y1, y2, y3}) do
    a = y2 - y1
    b = y3 - y2
    c = b - a
    y2 + n / 2.0 * (a + b + n * c)
  end

  # Altitude function using Lagrange-interpolated Moon position.
  # This mimics the Meeus Ch.15 approach where the Moon's geocentric
  # RA, Dec, and distance are interpolated from 3 daily tabular points.
  defp lagrange_topocentric_f(dynamical_time, interp, nutation, observer, limb) do
    {lat, lng, rho_sin_phi, rho_cos_phi} = observer
    n = (dynamical_time - interp.dt_center) / interp.interval

    ra_geo = lagrange_3pt(n, interp.ra)
    dec_geo = lagrange_3pt(n, interp.dec)
    dist_km = lagrange_3pt(n, interp.dist)

    # Normalize RA to [0, 360)
    ra_geo = :math.fmod(ra_geo, 360.0)
    ra_geo = if ra_geo < 0, do: ra_geo + 360.0, else: ra_geo

    semi_diam = :math.asin(@moon_radius_km / dist_km) * 180.0 / :math.pi()
    parallax = Ephemeris.equatorial_horizontal_parallax(dist_km)
    sin_pi = :math.sin(to_rad(parallax))

    gast = Coordinates.gast(dynamical_time, nutation)
    h_geo = fmod(gast + lng - ra_geo, 360.0)
    h_geo = if h_geo > 180.0, do: h_geo - 360.0, else: h_geo

    # Meeus Ch.40 topocentric correction
    delta_alpha_rad =
      :math.atan2(
        -rho_cos_phi * sin_pi * sin_d(h_geo),
        cos_d(dec_geo) - rho_cos_phi * sin_pi * cos_d(h_geo)
      )

    dec_topo_rad =
      :math.atan2(
        (sin_d(dec_geo) - rho_sin_phi * sin_pi) * :math.cos(delta_alpha_rad),
        cos_d(dec_geo) - rho_cos_phi * sin_pi * cos_d(h_geo)
      )

    h_topo = h_geo - delta_alpha_rad * 180.0 / :math.pi()

    sin_alt =
      sin_d(lat) * :math.sin(dec_topo_rad) +
        cos_d(lat) * :math.cos(dec_topo_rad) * cos_d(h_topo)

    alt_geom = :math.asin(sin_alt) * 180.0 / :math.pi()

    case limb do
      :upper -> alt_geom + semi_diam + @std_refraction_deg
      :center -> alt_geom + @std_refraction_deg
    end
  end

  # ── Bisection ────────────────────────────────────────────────────────────────

  # Bisection using a generic altitude function (for :lagrange and :direct modes)
  defp bisect_with_fn(dt_lo, _f_lo, dt_hi, _f_hi, _f, 0),
    do: (dt_lo + dt_hi) / 2.0

  defp bisect_with_fn(dt_lo, f_lo, dt_hi, f_hi, f, iters) do
    if dt_hi - dt_lo <= @bisect_tol_s do
      (dt_lo + dt_hi) / 2.0
    else
      dt_mid = (dt_lo + dt_hi) / 2.0
      f_mid = f.(dt_mid)

      if f_lo * f_mid <= 0.0 do
        bisect_with_fn(dt_lo, f_lo, dt_mid, f_mid, f, iters - 1)
      else
        bisect_with_fn(dt_mid, f_mid, dt_hi, f_hi, f, iters - 1)
      end
    end
  end

  # ── Standard refraction constant (USNO / timeanddate.com) ───────────────────

  # Fixed 34-arcminute standard-atmosphere refraction, expressed in degrees.
  # The USNO defines moonrise/moonset using this constant (RST_defs page):
  #   zd_centre = 90° + 34' + angular_radius − horizontal_parallax
  # timeanddate.com follows the same convention. Using 34' here rather than
  # a formula (e.g. Bennett's ~38' at −0.26° apparent altitude) ensures our
  # results agree with both references to within their 1-minute display precision.

  # ── Observer geocentric factors (Meeus Ch.11) ────────────────────────────────

  defp geocentric_observer(lat_deg, elev_m) do
    elev_km = elev_m / 1000.0
    u = :math.atan(@geodetic_factor * :math.tan(to_rad(lat_deg)))

    rho_sin_phi =
      @geodetic_factor * :math.sin(u) +
        elev_km / @earth_equatorial_radius_km * sin_d(lat_deg)

    rho_cos_phi =
      :math.cos(u) +
        elev_km / @earth_equatorial_radius_km * cos_d(lat_deg)

    {rho_sin_phi, rho_cos_phi}
  end

  # ── Time zone helpers ────────────────────────────────────────────────────────

  defp requested_time_zone(location, options) do
    case Keyword.get(options, :time_zone, :default) do
      :utc -> {:ok, "Etc/UTC"}
      :default -> resolve_time_zone(location, options)
      tz -> {:ok, tz}
    end
  end

  defp to_requested_zone(utc_dt, {:ok, tz}, options),
    do: Time.shift_zone(utc_dt, tz, Keyword.get(options, :time_zone_database, :configured))

  defp to_requested_zone(_utc_dt, error, _options), do: error

  # `Astro.Time.timezone_at/2` uses tz_world when no resolver is given,
  # and checks a resolver and what it returns.
  defp resolve_time_zone(location, options) do
    location
    |> Astro.Location.normalize_location()
    |> Time.timezone_at(Keyword.get(options, :time_zone_resolver))
  end

  # ── Math helpers ─────────────────────────────────────────────────────────────

  defp sin_d(deg), do: :math.sin(to_rad(deg))
  defp cos_d(deg), do: :math.cos(to_rad(deg))
  defp to_rad(deg), do: deg * :math.pi() / 180.0

  defp fmod(x, m) when x >= 0, do: :math.fmod(x, m)
  defp fmod(x, m), do: :math.fmod(x, m) + m
end
