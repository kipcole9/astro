defmodule Astro.Solar.SunRiseSet do
  @moduledoc """
  Computes sunrise and sunset times using the JPL DE440s ephemeris and a
  scan-and-bisect algorithm.

  This module is the implementation behind `Astro.sunrise/3` and
  `Astro.sunset/3`.

  ## Algorithm

  The same coarse-scan / binary-search framework used by `Astro.Lunar.MoonRiseSet` is
  applied to the Sun. Because the Sun's equatorial horizontal parallax is only
  ~8.7 arcseconds (≈ 0.002°), no topocentric correction is required; the
  geocentric position is used directly.

  The event condition matches the USNO / timeanddate.com standard:

      geometric_alt_centre = −50′/60°

  where 50′ = 34′ (standard refraction) + 16′ (solar semi-diameter). This
  fixed threshold is the same constant used by virtually every published sunrise/
  sunset table and is independent of the actual solar distance on the day.

  ## Accuracy

  ### Comparison with timeanddate.com

  Expected agreement with [timeanddate.com](https://www.timeanddate.com) to
  within their 1-minute display resolution for all latitudes where sunrise and
  sunset occur and where the location has a flat mathematical horizon. The test
  suite validates 343 cases across five cities (Sydney, Moscow, New York,
  Beijing, São Paulo) against reference data with a ±1 minute tolerance.

  ### Comparison with Skyfield

  [Skyfield](https://rhodesmill.org/skyfield/) is a high-accuracy Python
  astronomy library that also uses JPL ephemerides (DE421/DE440) for solar
  position and a numerical root-finding approach. The two implementations
  share the same underlying positional data source and a similar solver
  strategy (coarse scan then bisection). Every 7th day from 1950 to 2050
  at nine places below 60° of latitude, they agree to within 1.6 seconds,
  0.8 seconds on average. Residual differences arise from:

  * Skyfield uses the Sun's apparent semi-diameter, where this module uses
    the conventional 16′. This is most of the difference, and grows where
    the Sun crosses the horizon at a shallow angle, to 18 seconds at
    Tromsø.

  * Not the precession or the nutation, which are IAU 2006 and IAU 2000B
    in both. This module finds the nutation once for the scan of a
    search window and once for each bisected bracket, rather than for
    every sample: it changes by under 0.2″ over the window, and much less
    over a bracket, which leaves the result unchanged to 0.01 s.

  * Skyfield's refraction model optionally accounts for observer elevation
    and temperature/pressure, whereas this module uses the fixed 34′ standard
    atmosphere constant.

  ### Comparison with NOAA Solar Calculator

  The [NOAA Solar Calculator](https://gml.noaa.gov/grad/solcalc/) uses the
  Meeus analytical polynomial series for solar position and an iterative
  formula for the rise/set time. Differences between this module and the
  NOAA approach are typically under 30 seconds and arise from:

  * This module evaluates solar positions from the JPL DE440s numerical
    ephemeris (Chebyshev polynomials fitted to a full n-body integration),
    while the NOAA algorithm uses truncated analytical series from Meeus.
  * This module applies a variable ΔT correction based on IERS observations
    (1972–2025) and Meeus polynomial approximations for historical dates,
    while the NOAA calculator uses a simpler ΔT model.
  * This module uses a scan-and-bisect solver with 0.01 s tolerance,
    while the NOAA algorithm uses an iterative analytical formula.

  For all three references the dominant error source is real-atmosphere
  refraction variation (±2 arcmin ≈ ±10 s at the horizon), which none
  of these implementations model.

  ## Solar elevation options

  The `:solar_elevation` option controls which event is computed. The
  terminology can be confusing because different references use
  "solar elevation", "solar zenith angle", and "solar depression" to
  describe overlapping concepts.

  | Term | Definition | Relationship |
  |---|---|---|
  | **Geometric altitude** | Angle of the Sun's centre above the geometric (airless) horizon, measured from 0° (horizon) to +90° (zenith). | — |
  | **Solar zenith angle** | Complement of altitude: 90° − altitude. 0° at the zenith, 90° at the horizon. | zenith = 90° − altitude |
  | **Solar depression** | Angle below the horizon, i.e. the negation of a negative altitude. Used for twilight thresholds. | depression = −altitude (when Sun is below horizon) |

  Sunrise and sunset occur when the Sun's geometric altitude crosses a
  threshold that accounts for atmospheric refraction (34′) and the Sun's
  angular semi-diameter (16′). The named `:solar_elevation` values and
  their corresponding thresholds are:

  | Option | Zenith angle | Altitude threshold | Description |
  |---|---|---|---|
  | `:geometric` | 90°50′ | −0.8333° | **Standard sunrise/sunset.** Upper limb of the Sun appears to touch the horizon after accounting for standard atmospheric refraction. |
  | `:civil` | 96° | −6° | **Civil twilight.** Enough light for outdoor activities without artificial lighting. The horizon is clearly visible. |
  | `:nautical` | 102° | −12° | **Nautical twilight.** The horizon is faintly visible at sea. Bright stars are visible for celestial navigation. |
  | `:astronomical` | 108° | −18° | **Astronomical twilight.** The sky is dark enough for astronomical observations of faint objects. |
  | Custom number N | N° | −(N − 90)° | A custom zenith angle in degrees, converted to an altitude threshold. |

  Note: the `:geometric` option name is historical. Despite its name, the
  `:geometric` threshold does include standard atmospheric refraction (34′)
  and solar semi-diameter (16′). A truly geometric (airless, centre-of-disk)
  event would use a custom value of 90.0.

  ## Required setup

  The JPL DE440s ephemeris file must be present:

  * Download `de440s.bsp` from
    https://naif.jpl.nasa.gov/pub/naif/generic_kernels/spk/planets/de440s.bsp
    to the `priv` directory.

  """

  alias Astro.{Coordinates, Solar, Time}

  # Coarse scan step (seconds). The Sun is always visible for at least a few
  # minutes when it rises, so 24-minute steps bracket the event reliably.
  @scan_step_s 1_440

  # See Astro.Lunar.MoonRiseSet for the rationale.  The same solar-midnight defect applies
  # here: −14 h / +38 h relative to UTC midnight covers every civil timezone.
  # The Sun rises at most once per 24 h so at most three events appear in the
  # 52-hour window; the correct one is selected by filtering on local date.
  @scan_pre_window_s 14 * 3_600
  @scan_window_s 52 * 3_600

  # The largest `:utc_offset`, in seconds, whose local days the scan covers.
  @largest_utc_offset_seconds 14 * 3_600

  # Bisection precision target (seconds).
  @bisect_tol_s 0.01

  # Maximum bisection iterations (safety cap).
  @bisect_max 60

  # USNO / timeanddate.com event condition for sunrise/sunset:
  # geometric zenith distance of the Sun's centre = 90° + 50′
  # ↔ geometric altitude = −50′/60°
  # where 50′ = 34′ (standard refraction) + 16′ (solar semi-diameter).
  # The solar semi-diameter is nearly constant (≈15.8′–16.3′); the
  # traditional round value of 16′ is used by USNO and timeanddate.com.
  @h0_deg -(50.0 / 60.0)

  # The Sun's centre on the horizon: refraction alone, 34′.
  @h0_center_deg -(34.0 / 60.0)

  # ── Public API ───────────────────────────────────────────────────────────────

  @doc """
  Returns the sunrise time for a given location and date.

  Computes the moment when the upper limb of the Sun appears to cross the
  horizon (or the configured `:solar_elevation` threshold) using solar
  positions derived from the JPL DE440s ephemeris.

  ### Arguments

  * `location` is a `{longitude, latitude}` tuple, a `t:Geo.Point.t/0`,
    or a `t:Geo.PointZ.t/0`. Longitude and latitude are in degrees
    (west/south negative).

  * `moment` is a moment (float Gregorian days since 0000-01-01)
    representing UTC midnight of the requested date. Use
    `Astro.Time.date_time_to_moment/1` to convert from a `Date` or
    `DateTime`.

  * `options` is a keyword list of options.

  ### Options

  * `:solar_elevation` is the threshold that defines the event.

    * `:geometric`, the default, is the standard sunrise, when the upper
      limb of the Sun appears to touch the horizon: a zenith angle of
      90°50′, allowing 34′ for refraction and 16′ for the Sun's
      semi-diameter.

    * `:civil` puts the centre of the Sun 6° below the horizon, the
      boundary of civil twilight.

    * `:nautical` puts it 12° below the horizon, the boundary of nautical
      twilight.

    * `:astronomical` puts it 18° below the horizon, the boundary of
      astronomical twilight.

    * A number is a zenith angle in degrees, where 90 is the geometric
      horizon with no correction for refraction or semi-diameter.

  * `:time_zone` is the time zone of the returned date time: `:default`,
    the time zone of the location, which is the default; `:utc`; or a
    time zone name.

  * `:time_zone_database` is the module implementing the
    `Calendar.TimeZoneDatabase` behaviour. The default, `:configured`, is
    the application's configured time zone database.

  * `:time_zone_resolver` is a 1-arity function that receives a
    `%Geo.Point{}` and returns `{:ok, time_zone_name}` or
    `{:error, reason}`. The default is `TzWorld.timezone_at/1` when
    `:tz_world` is a dependency.

  ### Returns

  * `{:ok, datetime}` where `datetime` is a `t:DateTime.t/0` in the
    requested time zone.

  * `{:error, :no_time}` if there is no sunrise on the requested date at
    the given location, as in polar night or midnight sun.

  * `{:error, :invalid_solar_elevation}` if `:solar_elevation` is neither
    a number nor one of the names above.

  * `{:error, :time_zone_not_found}` if the requested time zone is
    unknown.

  * `{:error, :time_zone_not_resolved}` if the time zone cannot be
    resolved from the location.

  * `{:error, :tz_world_data_not_installed}` if `:tz_world` is a
    dependency but its time zone data has not been downloaded. Run
    `mix tz_world.update` to install it.

  * `{:error, :utc_only_time_zone_database}` if the sunrise is requested
    in a time zone other than UTC and no time zone database is
    configured.

  ### Examples

      iex> moment = Astro.Time.date_time_to_moment(~D[2019-12-04])
      iex> {:ok, sunrise} = Astro.Solar.SunRiseSet.sunrise({151.20666584, -33.8559799094}, moment, time_zone: :utc)
      iex> sunrise.hour
      18
      iex> sunrise.minute
      37

  """
  @spec sunrise(Astro.location(), number(), keyword()) ::
          {:ok, DateTime.t()} | {:error, atom()}
  def sunrise(location, moment, options \\ []) when is_number(moment) do
    sun_event(location, moment, :rise, options)
  end

  @doc """
  Returns the sunset time for a given location and date.

  Computes the moment when the upper limb of the Sun appears to cross below
  the horizon (or the configured `:solar_elevation` threshold) using solar
  positions derived from the JPL DE440s ephemeris.

  ### Arguments

  * `location` is a `{longitude, latitude}` tuple, a `t:Geo.Point.t/0`,
    or a `t:Geo.PointZ.t/0`. Longitude and latitude are in degrees
    (west/south negative).

  * `moment` is a moment (float Gregorian days since 0000-01-01)
    representing UTC midnight of the requested date. Use
    `Astro.Time.date_time_to_moment/1` to convert from a `Date` or
    `DateTime`.

  * `options` is a keyword list of options.

  ### Options

  * `:solar_elevation` is the threshold that defines the event.

    * `:geometric`, the default, is the standard sunset, when the upper
      limb of the Sun appears to touch the horizon: a zenith angle of
      90°50′, allowing 34′ for refraction and 16′ for the Sun's
      semi-diameter.

    * `:civil` puts the centre of the Sun 6° below the horizon, the
      boundary of civil twilight.

    * `:nautical` puts it 12° below the horizon, the boundary of nautical
      twilight.

    * `:astronomical` puts it 18° below the horizon, the boundary of
      astronomical twilight.

    * A number is a zenith angle in degrees, where 90 is the geometric
      horizon with no correction for refraction or semi-diameter.

  * `:time_zone` is the time zone of the returned date time: `:default`,
    the time zone of the location, which is the default; `:utc`; or a
    time zone name.

  * `:time_zone_database` is the module implementing the
    `Calendar.TimeZoneDatabase` behaviour. The default, `:configured`, is
    the application's configured time zone database.

  * `:time_zone_resolver` is a 1-arity function that receives a
    `%Geo.Point{}` and returns `{:ok, time_zone_name}` or
    `{:error, reason}`. The default is `TzWorld.timezone_at/1` when
    `:tz_world` is a dependency.

  ### Returns

  * `{:ok, datetime}` where `datetime` is a `t:DateTime.t/0` in the
    requested time zone.

  * `{:error, :no_time}` if there is no sunset on the requested date at
    the given location, as in polar night or midnight sun.

  * `{:error, :invalid_solar_elevation}` if `:solar_elevation` is neither
    a number nor one of the names above.

  * `{:error, :time_zone_not_found}` if the requested time zone is
    unknown.

  * `{:error, :time_zone_not_resolved}` if the time zone cannot be
    resolved from the location.

  * `{:error, :tz_world_data_not_installed}` if `:tz_world` is a
    dependency but its time zone data has not been downloaded. Run
    `mix tz_world.update` to install it.

  * `{:error, :utc_only_time_zone_database}` if the sunset is requested
    in a time zone other than UTC and no time zone database is
    configured.

  ### Examples

      iex> moment = Astro.Time.date_time_to_moment(~D[2019-12-04])
      iex> {:ok, sunset} = Astro.Solar.SunRiseSet.sunset({151.20666584, -33.8559799094}, moment, time_zone: :utc)
      iex> sunset.hour
      8
      iex> sunset.minute
      53

  """
  @spec sunset(Astro.location(), number(), keyword()) ::
          {:ok, DateTime.t()} | {:error, atom()}
  def sunset(location, moment, options \\ []) when is_number(moment) do
    sun_event(location, moment, :set, options)
  end

  @doc """
  Returns whether the Sun is above the rise/set horizon at a given instant.

  This is used to distinguish polar day from polar night on dates where the
  Sun neither rises nor sets within the local calendar day. During such a
  period the Sun stays above (polar day) or below (polar night) the horizon
  for the entire 24 hours, so any instant within the day yields the correct
  answer.

  ### Arguments

  * `location` is the location as a `{longitude, latitude}` tuple,
    a `t:Geo.Point.t/0` or a `t:Geo.PointZ.t/0`.

  * `moment` is a moment (float Gregorian days since 0000-01-01).

  * `options` is a keyword list of options.

  ### Options

  * `:solar_elevation` is the threshold, as for `sunrise/3` and
    `sunset/3`. The default is `:geometric`. An unknown value raises
    `ArgumentError`, since a predicate has no error to return.

  ### Returns

  * `true` if the Sun's upper limb is at or above the event threshold,
    otherwise `false`.

  ### Examples

      iex> sydney = {151.20666584, -33.8559799094}
      iex> Astro.Solar.SunRiseSet.sun_above_horizon?(sydney, Astro.Time.date_time_to_moment(~U[2019-12-04 02:00:00Z]))
      true
      iex> Astro.Solar.SunRiseSet.sun_above_horizon?(sydney, Astro.Time.date_time_to_moment(~U[2019-12-04 14:00:00Z]))
      false

  """
  @spec sun_above_horizon?(Astro.location(), number(), keyword()) :: boolean()
  def sun_above_horizon?(location, moment, options \\ []) when is_number(moment) do
    %Geo.PointZ{coordinates: {lng, lat, _elev_m}} =
      Astro.Location.normalize_location(location)

    # A predicate cannot return an error tuple without it reading as `true`.
    case h0_from_options(options) do
      {:ok, h0} ->
        dynamical_time = Time.dynamical_time_from_moment(moment)
        nutation = Coordinates.nutation(dynamical_time)
        altitude_f(dynamical_time, %{lat: lat, lng: lng, h0: h0, nutation: nutation}) >= 0.0

      {:error, :invalid_solar_elevation} ->
        raise ArgumentError,
              "invalid :solar_elevation #{inspect(Keyword.get(options, :solar_elevation))}"

      {:error, :invalid_limb} ->
        raise ArgumentError, "invalid :limb #{inspect(Keyword.get(options, :limb))}"
    end
  end

  # ── Core ─────────────────────────────────────────────────────────────────────

  defp sun_event(location, moment, event, options) do
    %Geo.PointZ{coordinates: {lng, lat, _elev_m}} =
      Astro.Location.normalize_location(location)

    date = Date.from_gregorian_days(trunc(moment))

    dt_midnight = Time.dynamical_time_from_moment(moment)
    dt_start = dt_midnight - @scan_pre_window_s
    dt_end = dt_start + @scan_window_s

    with {:ok, h0} <- h0_from_options(options),
         :ok <- validate_utc_offset(options) do
      site = %{lat: lat, lng: lng, h0: h0}
      find_sun_event(dt_start, dt_end, event, date, location, site, options)
    end
  end

  defp find_sun_event(dt_start, dt_end, event, date, location, site, options) do
    # The nutation changes by under 0.2″ over the window, so the scan, which
    # only looks for changes of sign, uses one value for all of it; each
    # bisection finds its own for its bracket, within 12 minutes of every
    # time it samples.
    scan_site = Map.put(site, :nutation, Coordinates.nutation((dt_start + dt_end) / 2.0))

    # The scan is lazy: the samples are taken in order and stop at the first
    # bracket whose event falls on `date`, the one an eager scan of the whole
    # window would also have chosen, so the samples after it, half the
    # window or more, are never computed.
    brackets =
      Stream.iterate(dt_start, &(&1 + @scan_step_s))
      |> Stream.take_while(&(&1 <= dt_end))
      |> Stream.map(fn dynamical_time ->
        {dynamical_time, altitude_f(dynamical_time, scan_site)}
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
      |> Enum.find_value(fn {[{dt_lo, f_lo}, {dt_hi, f_hi}], time_zone} ->
        bracket_site = Map.put(site, :nutation, Coordinates.nutation((dt_lo + dt_hi) / 2.0))

        dt_lo
        |> bisect(f_lo, dt_hi, f_hi, bracket_site, @bisect_max)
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

  # Convert the :solar_elevation option to an altitude threshold in degrees.
  #
  # The solar_elevation values follow the convention from `Astro.sunrise/3`:
  #   :geometric (90°)      → h0 = −50′/60° (refraction 34′ + semi-diameter 16′)
  #   :civil (96°)           → h0 = −6°
  #   :nautical (102°)       → h0 = −12°
  #   :astronomical (108°)   → h0 = −18°
  #   custom number N        → h0 = −(N − 90°)
  #
  # `limb: :center` puts the Sun's centre, rather than its upper limb, on
  # the horizon for `:geometric`: h0 = −34′, refraction alone. It does not
  # change the twilights, which are defined by the centre already.
  defp h0_from_options(options) do
    limb = Keyword.get(options, :limb, :upper)
    elevation = Keyword.get(options, :solar_elevation, :geometric)

    if limb in [:upper, :center] do
      h0_for(elevation, limb)
    else
      {:error, :invalid_limb}
    end
  end

  defp h0_for(:geometric, :upper) do
    {:ok, @h0_deg}
  end

  defp h0_for(:geometric, :center) do
    {:ok, @h0_center_deg}
  end

  defp h0_for(:civil, _limb) do
    {:ok, -6.0}
  end

  defp h0_for(:nautical, _limb) do
    {:ok, -12.0}
  end

  defp h0_for(:astronomical, _limb) do
    {:ok, -18.0}
  end

  defp h0_for(degrees, _limb) when is_number(degrees) do
    {:ok, -(degrees - 90.0)}
  end

  defp h0_for(_other, _limb) do
    {:error, :invalid_solar_elevation}
  end

  # ── Altitude function ────────────────────────────────────────────────────────

  # f(dynamical_time) = geometric_alt_centre(dynamical_time) − h0
  #
  # Event occurs at f = 0, i.e. when the Sun's geometric altitude equals h0.
  # Positive f: Sun above the event threshold.
  # Negative f: Sun below the event threshold.
  defp altitude_f(dynamical_time, %{lat: lat, lng: lng, h0: h0, nutation: nutation}) do
    moment = Time.dynamical_time_to_moment(dynamical_time)
    {ra, dec, _distance} = Solar.solar_position(moment, nutation)

    gast = Coordinates.gast(dynamical_time, nutation)
    h = fmod(gast + lng - ra, 360.0)
    h = if h > 180.0, do: h - 360.0, else: h

    sin_alt =
      sin_d(lat) * sin_d(dec) +
        cos_d(lat) * cos_d(dec) * cos_d(h)

    alt = :math.asin(sin_alt) * 180.0 / :math.pi()
    alt - h0
  end

  # ── Bisection ────────────────────────────────────────────────────────────────

  defp bisect(dt_lo, _f_lo, dt_hi, _f_hi, _site, 0),
    do: (dt_lo + dt_hi) / 2.0

  defp bisect(dt_lo, f_lo, dt_hi, f_hi, site, iters) do
    if dt_hi - dt_lo <= @bisect_tol_s do
      (dt_lo + dt_hi) / 2.0
    else
      dt_mid = (dt_lo + dt_hi) / 2.0
      f_mid = altitude_f(dt_mid, site)

      if f_lo * f_mid <= 0.0 do
        bisect(dt_lo, f_lo, dt_mid, f_mid, site, iters - 1)
      else
        bisect(dt_mid, f_mid, dt_hi, f_hi, site, iters - 1)
      end
    end
  end

  # ── Time helpers ─────────────────────────────────────────────────────────────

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
