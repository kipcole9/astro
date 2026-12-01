defmodule Astro.SkyfieldEventsTest do
  use ExUnit.Case, async: true

  alias Astro.{Lunar, Solar, Time}

  # Julian day of 0000-01-01 00:00, the zero of an Astro moment.
  @julian_day_of_moment_zero 1_721_059.5
  @seconds_per_day 86_400.0
  @seasons %{"0" => :march, "1" => :june, "2" => :september, "3" => :december}

  @events "test/data/skyfield_events.csv"
          |> File.read!()
          |> String.split("\n", trim: true)
          |> Enum.reject(&String.starts_with?(&1, "#"))
          |> Enum.map(&String.split(&1, ","))

  # Skyfield's UTC before 1972 is TAI − 10 s rather than UT, and after
  # 2025 both libraries extrapolate ΔT, so UTC is compared only between.
  @utc_years 1972..2025

  describe "equinoxes and solstices agree with Skyfield" do
    test "to within 0.1 seconds of Terrestrial Time, 1901–2099" do
      for ["season", code, tt_julian_day, utc] <- @events do
        {:ok, sky_utc, 0} = DateTime.from_iso8601(utc)
        {:ok, astro} = Solar.equinox_and_solstice(sky_utc.year, @seasons[code])

        assert_within(astro, tt_julian_day, sky_utc, 0.1)
      end
    end
  end

  describe "new and full moons agree with Skyfield" do
    test "to within 0.2 seconds of Terrestrial Time, 1972–2025" do
      for ["phase", code, tt_julian_day, utc] <- @events do
        {:ok, sky_utc, 0} = DateTime.from_iso8601(utc)
        search_from = Time.date_time_to_moment(sky_utc) - 0.5

        moment =
          if code == "0" do
            Lunar.date_time_new_moon_at_or_after(search_from)
          else
            Lunar.date_time_lunar_phase_at_or_after(search_from, Lunar.full_moon_phase())
          end

        {:ok, astro} = Time.date_time_from_moment(moment)
        assert_within(astro, tt_julian_day, sky_utc, 0.2)
      end
    end

    test "the new moon search and the phase search find the same instant" do
      start = Time.date_time_to_moment(~D[1990-01-01])

      for lunation <- 0..300 do
        t = start + lunation * 29.53
        new_moon = Lunar.date_time_new_moon_at_or_after(t)
        by_phase = Lunar.date_time_lunar_phase_at_or_after(t, Lunar.new_moon_phase())

        assert abs(new_moon - by_phase) * @seconds_per_day < 0.001
      end
    end
  end

  describe "events outside the ephemeris" do
    test "equinoxes and solstices fall back to the Meeus series" do
      assert {:ok, %DateTime{year: 1500, month: 3}} = Solar.equinox_and_solstice(1500, :march)
      assert {:ok, %DateTime{year: 2500, month: 12}} = Solar.equinox_and_solstice(2500, :december)
    end
  end

  describe "nutation and mean obliquity agree with Skyfield (IAU 2000B, IAU 2006)" do
    # Skyfield 1.55 `iau2000b_radians/1` and `mean_obliquity/1`, in radians,
    # at Julian centuries of TT from J2000.0.
    @nutation_references [
      {-1.0, 8.409560635193584e-05, -1.111678223733268e-05, 4.093196610614512e-01},
      {0.0, -6.754261253992231e-05, -2.797092331098566e-05, 4.090926006005828e-01},
      {0.2345, -4.478868635760430e-05, 3.536917130724592e-05, 4.090393525125229e-01},
      {1.0, 1.586677813945249e-05, 4.162057618703118e-05, 4.088655383587417e-01}
    ]

    # 1e-12 radians is 0.2 microarcseconds.
    test "to within 1e-12 radians" do
      for {julian_centuries, d_psi, d_eps, mean_obliquity} <- @nutation_references do
        {astro_d_psi, astro_d_eps, astro_mean_obliquity} = Astro.Earth.nutation(julian_centuries)

        assert abs(astro_d_psi - d_psi) < 1.0e-12
        assert abs(astro_d_eps - d_eps) < 1.0e-12
        assert abs(astro_mean_obliquity - mean_obliquity) < 1.0e-12
      end
    end
  end

  describe "precession and frame bias agree with Skyfield (IAU 2006)" do
    # Skyfield 1.55 `compute_precession(jd).dot(ICRS_to_J2000)` applied to
    # the x and z axes, at TT Julian days 2415020.0 and 2488070.0.
    @references [
      {-100, {1.0, 0.0, 0.0}, {0.999702946582, -0.022351353455, -0.009717797807}},
      {-100, {0.0, 0.0, 1.0}, {0.009717796148, -0.000108693317, 0.999952775197}},
      {100, {1.0, 0.0, 0.0}, {0.999702683765, 0.022364985646, 0.009713469473}},
      {100, {0.0, 0.0, 1.0}, {-0.009713472617, -0.000108496403, 0.999952817226}}
    ]

    test "to within 1e-9 radians at 1900 and 2100" do
      for {years, vector, {sx, sy, sz}} <- @references do
        dynamical_time = years * 365.25 * @seconds_per_day
        julian_centuries = Time.julian_centuries_from_dynamical_time(dynamical_time)
        {_d_psi, _d_eps, mean_obliquity} = Astro.Earth.nutation(julian_centuries)

        # No nutation, which leaves the frame bias and precession.
        {x, y, z} =
          Astro.Coordinates.icrf_to_true_equator(
            vector,
            dynamical_time,
            {0.0, 0.0, mean_obliquity}
          )

        assert abs(x - sx) < 1.0e-9
        assert abs(y - sy) < 1.0e-9
        assert abs(z - sz) < 1.0e-9
      end
    end
  end

  defp assert_within(astro, tt_julian_day, sky_utc, tolerance) do
    astro_moment = Time.date_time_to_moment(astro)
    astro_tt = Time.dynamical_from_universal(astro_moment)
    sky_tt = String.to_float(tt_julian_day) - @julian_day_of_moment_zero
    tt_difference = abs(astro_tt - sky_tt) * @seconds_per_day

    assert tt_difference < tolerance,
           "#{sky_utc}: #{Float.round(tt_difference, 3)} s from Skyfield in TT"

    if sky_utc.year in @utc_years do
      utc_difference = abs(DateTime.diff(astro, sky_utc, :microsecond)) / 1_000_000

      # UT1 and UTC differ by up to 0.9 seconds.
      assert utc_difference < tolerance + 0.9,
             "#{sky_utc}: #{Float.round(utc_difference, 3)} s from Skyfield in UTC"
    end
  end
end
