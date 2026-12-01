defmodule Astro.Earth do
  @moduledoc """
  Earth constants, nutation, and elevation-related corrections
  for rise/set calculations.

  This module provides physical and geometric constants for the
  Earth (equatorial radius, atmospheric refraction, apparent solar
  radius, mean obliquity) together with the IAU 2000B nutation
  and the IAU 2006 mean obliquity and elevation adjustments used by the rise/set algorithms
  in `Astro.Solar.SunRiseSet` and `Astro.Lunar.MoonRiseSet`.

  ## Function groups

  ### Physical constants

  * `earth_radius/0` — equatorial radius in kilometers
  * `obliquity_j2000/0` — mean obliquity of the ecliptic at J2000.0

  ### Optical constants

  * `refraction/0` — standard atmospheric refraction at the horizon
  * `solar_radius/0` — apparent solar semi-diameter at the horizon

  ### Nutation

  * `nutation/1` — IAU 2000B nutation in longitude and obliquity, and the IAU 2006 mean obliquity

  ### Observer geometry

  * `horizon_distance/1` — geometric distance to the horizon
  * `elevation_adjustment/1` — dip angle correction for observer elevation
  * `adjusted_solar_elevation/2` — combined refraction, radius and elevation correction

  """
  alias Astro.Time

  import Astro.Math, only: [to_degrees: 1]

  @meters_per_kilometer 1000.0

  @geometric_solar_elevation 90.0

  # 34 arc minutes in degrees
  @refraction 34.0 / 60.0

  # 16 arc minutes in degrees
  @solar_radius 16.0 / 60.0

  # Mean obliquity in degrees
  @obliquity 23.4397

  # Arcseconds per degree
  @arcsec_per_deg 3600.0

  # Equatorial radius in kilometers
  @earth_radius 6_378.1366
  @earth_radius_m @earth_radius * @meters_per_kilometer

  # The IAU 2000B nutation (McCarthy and Luzum 2003; IERS Conventions 2010,
  # section 5.5.1): the 77 largest lunisolar terms of IAU 2000A. Each row is
  # the multipliers of the Delaunay arguments {l, l', F, D, Ω}, then A, A',
  # A'', B, B' and B'' in units of 0.1 µas, where
  #   Δψ = Σ (A + A′t) sin(arg) + A″ cos(arg)
  #   Δε = Σ (B + B′t) cos(arg) + B″ sin(arg).
  @nutation_terms [
    {0, 0, 0, 0, 1, -172_064_161.0, -174_666.0, 33_386.0, 92_052_331.0, 9086.0, 15_377.0},
    {0, 0, 2, -2, 2, -13_170_906.0, -1675.0, -13_696.0, 5_730_336.0, -3015.0, -4587.0},
    {0, 0, 2, 0, 2, -2_276_413.0, -234.0, 2796.0, 978_459.0, -485.0, 1374.0},
    {0, 0, 0, 0, 2, 2_074_554.0, 207.0, -698.0, -897_492.0, 470.0, -291.0},
    {0, 1, 0, 0, 0, 1_475_877.0, -3633.0, 11_817.0, 73_871.0, -184.0, -1924.0},
    {0, 1, 2, -2, 2, -516_821.0, 1226.0, -524.0, 224_386.0, -677.0, -174.0},
    {1, 0, 0, 0, 0, 711_159.0, 73.0, -872.0, -6750.0, 0.0, 358.0},
    {0, 0, 2, 0, 1, -387_298.0, -367.0, 380.0, 200_728.0, 18.0, 318.0},
    {1, 0, 2, 0, 2, -301_461.0, -36.0, 816.0, 129_025.0, -63.0, 367.0},
    {0, -1, 2, -2, 2, 215_829.0, -494.0, 111.0, -95_929.0, 299.0, 132.0},
    {0, 0, 2, -2, 1, 128_227.0, 137.0, 181.0, -68_982.0, -9.0, 39.0},
    {-1, 0, 2, 0, 2, 123_457.0, 11.0, 19.0, -53_311.0, 32.0, -4.0},
    {-1, 0, 0, 2, 0, 156_994.0, 10.0, -168.0, -1235.0, 0.0, 82.0},
    {1, 0, 0, 0, 1, 63_110.0, 63.0, 27.0, -33_228.0, 0.0, -9.0},
    {-1, 0, 0, 0, 1, -57_976.0, -63.0, -189.0, 31_429.0, 0.0, -75.0},
    {-1, 0, 2, 2, 2, -59_641.0, -11.0, 149.0, 25_543.0, -11.0, 66.0},
    {1, 0, 2, 0, 1, -51_613.0, -42.0, 129.0, 26_366.0, 0.0, 78.0},
    {-2, 0, 2, 0, 1, 45_893.0, 50.0, 31.0, -24_236.0, -10.0, 20.0},
    {0, 0, 0, 2, 0, 63_384.0, 11.0, -150.0, -1220.0, 0.0, 29.0},
    {0, 0, 2, 2, 2, -38_571.0, -1.0, 158.0, 16_452.0, -11.0, 68.0},
    {0, -2, 2, -2, 2, 32_481.0, 0.0, 0.0, -13_870.0, 0.0, 0.0},
    {-2, 0, 0, 2, 0, -47_722.0, 0.0, -18.0, 477.0, 0.0, -25.0},
    {2, 0, 2, 0, 2, -31_046.0, -1.0, 131.0, 13_238.0, -11.0, 59.0},
    {1, 0, 2, -2, 2, 28_593.0, 0.0, -1.0, -12_338.0, 10.0, -3.0},
    {-1, 0, 2, 0, 1, 20_441.0, 21.0, 10.0, -10_758.0, 0.0, -3.0},
    {2, 0, 0, 0, 0, 29_243.0, 0.0, -74.0, -609.0, 0.0, 13.0},
    {0, 0, 2, 0, 0, 25_887.0, 0.0, -66.0, -550.0, 0.0, 11.0},
    {0, 1, 0, 0, 1, -14_053.0, -25.0, 79.0, 8551.0, -2.0, -45.0},
    {-1, 0, 0, 2, 1, 15_164.0, 10.0, 11.0, -8001.0, 0.0, -1.0},
    {0, 2, 2, -2, 2, -15_794.0, 72.0, -16.0, 6850.0, -42.0, -5.0},
    {0, 0, -2, 2, 0, 21_783.0, 0.0, 13.0, -167.0, 0.0, 13.0},
    {1, 0, 0, -2, 1, -12_873.0, -10.0, -37.0, 6953.0, 0.0, -14.0},
    {0, -1, 0, 0, 1, -12_654.0, 11.0, 63.0, 6415.0, 0.0, 26.0},
    {-1, 0, 2, 2, 1, -10_204.0, 0.0, 25.0, 5222.0, 0.0, 15.0},
    {0, 2, 0, 0, 0, 16_707.0, -85.0, -10.0, 168.0, -1.0, 10.0},
    {1, 0, 2, 2, 2, -7691.0, 0.0, 44.0, 3268.0, 0.0, 19.0},
    {-2, 0, 2, 0, 0, -11_024.0, 0.0, -14.0, 104.0, 0.0, 2.0},
    {0, 1, 2, 0, 2, 7566.0, -21.0, -11.0, -3250.0, 0.0, -5.0},
    {0, 0, 2, 2, 1, -6637.0, -11.0, 25.0, 3353.0, 0.0, 14.0},
    {0, -1, 2, 0, 2, -7141.0, 21.0, 8.0, 3070.0, 0.0, 4.0},
    {0, 0, 0, 2, 1, -6302.0, -11.0, 2.0, 3272.0, 0.0, 4.0},
    {1, 0, 2, -2, 1, 5800.0, 10.0, 2.0, -3045.0, 0.0, -1.0},
    {2, 0, 2, -2, 2, 6443.0, 0.0, -7.0, -2768.0, 0.0, -4.0},
    {-2, 0, 0, 2, 1, -5774.0, -11.0, -15.0, 3041.0, 0.0, -5.0},
    {2, 0, 2, 0, 1, -5350.0, 0.0, 21.0, 2695.0, 0.0, 12.0},
    {0, -1, 2, -2, 1, -4752.0, -11.0, -3.0, 2719.0, 0.0, -3.0},
    {0, 0, 0, -2, 1, -4940.0, -11.0, -21.0, 2720.0, 0.0, -9.0},
    {-1, -1, 0, 2, 0, 7350.0, 0.0, -8.0, -51.0, 0.0, 4.0},
    {2, 0, 0, -2, 1, 4065.0, 0.0, 6.0, -2206.0, 0.0, 1.0},
    {1, 0, 0, 2, 0, 6579.0, 0.0, -24.0, -199.0, 0.0, 2.0},
    {0, 1, 2, -2, 1, 3579.0, 0.0, 5.0, -1900.0, 0.0, 1.0},
    {1, -1, 0, 0, 0, 4725.0, 0.0, -6.0, -41.0, 0.0, 3.0},
    {-2, 0, 2, 0, 2, -3075.0, 0.0, -2.0, 1313.0, 0.0, -1.0},
    {3, 0, 2, 0, 2, -2904.0, 0.0, 15.0, 1233.0, 0.0, 7.0},
    {0, -1, 0, 2, 0, 4348.0, 0.0, -10.0, -81.0, 0.0, 2.0},
    {1, -1, 2, 0, 2, -2878.0, 0.0, 8.0, 1232.0, 0.0, 4.0},
    {0, 0, 0, 1, 0, -4230.0, 0.0, 5.0, -20.0, 0.0, -2.0},
    {-1, -1, 2, 2, 2, -2819.0, 0.0, 7.0, 1207.0, 0.0, 3.0},
    {-1, 0, 2, 0, 0, -4056.0, 0.0, 5.0, 40.0, 0.0, -2.0},
    {0, -1, 2, 2, 2, -2647.0, 0.0, 11.0, 1129.0, 0.0, 5.0},
    {-2, 0, 0, 0, 1, -2294.0, 0.0, -10.0, 1266.0, 0.0, -4.0},
    {1, 1, 2, 0, 2, 2481.0, 0.0, -7.0, -1062.0, 0.0, -3.0},
    {2, 0, 0, 0, 1, 2179.0, 0.0, -2.0, -1129.0, 0.0, -2.0},
    {-1, 1, 0, 1, 0, 3276.0, 0.0, 1.0, -9.0, 0.0, 0.0},
    {1, 1, 0, 0, 0, -3389.0, 0.0, 5.0, 35.0, 0.0, -2.0},
    {1, 0, 2, 0, 0, 3339.0, 0.0, -13.0, -107.0, 0.0, 1.0},
    {-1, 0, 2, -2, 1, -1987.0, 0.0, -6.0, 1073.0, 0.0, -2.0},
    {1, 0, 0, 0, 2, -1981.0, 0.0, 0.0, 854.0, 0.0, 0.0},
    {-1, 0, 0, 1, 0, 4026.0, 0.0, -353.0, -553.0, 0.0, -139.0},
    {0, 0, 2, 1, 2, 1660.0, 0.0, -5.0, -710.0, 0.0, -2.0},
    {-1, 0, 2, 4, 2, -1521.0, 0.0, 9.0, 647.0, 0.0, 4.0},
    {-1, 1, 0, 1, 1, 1314.0, 0.0, 0.0, -700.0, 0.0, 0.0},
    {0, -2, 2, -2, 1, -1283.0, 0.0, 0.0, 672.0, 0.0, 0.0},
    {1, 0, 2, 2, 1, -1331.0, 0.0, 8.0, 663.0, 0.0, 4.0},
    {-2, 0, 2, 2, 2, 1383.0, 0.0, -2.0, -594.0, 0.0, -2.0},
    {-1, 0, 0, 0, 2, 1405.0, 0.0, 4.0, -610.0, 0.0, 2.0},
    {1, 1, 2, -2, 2, 1290.0, 0.0, 0.0, -556.0, 0.0, 0.0}
  ]

  # The Delaunay arguments l, l', F, D and Ω to first order in Julian
  # centuries, as IAU 2000B takes them (Simon et al. 1994), in arcseconds:
  # the value at J2000.0 and the rate.
  @delaunay_arguments {
    {485_868.249036, 1_717_915_923.2178},
    {1_287_104.79305, 129_596_581.0481},
    {335_779.526232, 1_739_527_262.8478},
    {1_072_260.70369, 1_602_961_601.2090},
    {450_160.398036, -6_962_890.5431}
  }

  # IAU 2000B replaces the planetary terms of IAU 2000A with fixed offsets,
  # in arcseconds.
  @planetary_offset_psi -0.000135
  @planetary_offset_eps 0.000388

  # The IAU 2006 mean obliquity of the ecliptic in arcseconds, as polynomial
  # coefficients in Julian centuries of TT from J2000.0 (Capitaine et al.
  # 2003, eq. 39).
  @mean_obliquity [84_381.406, -46.836769, -0.0001831, 0.00200340, -0.000000576, -0.0000000434]

  @arcseconds_per_circle 1_296_000.0
  @arcsec_to_rad :math.pi() / (180.0 * 3600.0)
  @tenth_microarcsec_to_rad 1.0e-7 * :math.pi() / (180.0 * 3600.0)

  @doc false
  def meters_per_kilometer, do: @meters_per_kilometer

  @doc false
  def arcsec_per_deg, do: @arcsec_per_deg

  @doc """
  Returns an estimate of the effect of refraction
  (in degrees) applied to the calculation of sunrise and
  sunset times.

  Sunrise actually occurs before the Sun truly
  reaches the horizon because earth's atmosphere
  refracts the sun's image. At the horizon, the average
  amount of refraction is 34 arcminutes, though this
  amount varies based on atmospheric conditions.

  This effect is especially powerful for objects
  that appear close to the horizon, such as the
  rising or setting sun, because the light rays
  enter the earth's atmosphere at a particularly
  shallow angle. Because of refraction, the sun
  may be seen for several minutes before it actually
  rises in the morning and after it sets in the
  evening.

  The refraction angle is calculated using the formula
  from [Meeus](https://www.amazon.com/dp/0943396611) (2nd edition, chapter 15):

  ```
  R = 1 / tan(0° + 7.31 / (0° + 4.4)) ≈ 34 arcminutes = 0.5667°
  ```
  The [Astronomical Almanac](https://www.amazon.com/Astronomical-Almanac-2023-Comprehensive-Events/dp/B0BGZLFPF4/ref=sr_1_1)
  uses the same value.

  ### Returns

  * The refraction at the horizon in degrees.

  ### Examples

      iex> Astro.Earth.refraction()
      0.5666666666666667

  """
  @spec refraction :: Astro.degrees()
  def refraction do
    @refraction
  end

  @doc """
  Returns the Sun's apparent radius in degrees
  at sunrise/sunset.

  Unlike most other solar measurements, sunrise occurs
  when the Sun's upper limb, rather than its center,
  appears to cross the horizon. The apparent radius of
  the Sun at the horizon is 16 arc minutes.

  ### Returns

  * The apparent solar radius in degrees.

  ### Examples

      iex> Astro.Earth.solar_radius()
      0.26666666666666666

  """
  @spec solar_radius :: Astro.degrees()
  def solar_radius do
    @solar_radius
  end

  @doc """
  Returns the Earth's equatorial radius in kilometers.

  This value is the [IAU](https://iau-a3.gitlab.io/NSFA/NSFA_cbe.html#EarthRadius2009)
  current best estimate and the recommended value for
  astronomical calculations.

  ### Returns

  * The equatorial radius in kilometers.

  ### Examples

      iex> Astro.Earth.earth_radius()
      6378.1366

  """
  @spec earth_radius :: Astro.kilometers()
  def earth_radius do
    @earth_radius
  end

  @doc false
  def earth_radius_m do
    @earth_radius_m
  end

  @doc """
  Returns the geometric distance to the horizon in meters.

  Uses the exact formula `√(h² + 2Rh)` where `h` is the
  observer's elevation and `R` is the Earth's equatorial
  radius. Atmospheric refraction is not included.

  ### Arguments

  * `observer_elevation_m` is the observer's elevation above
    sea level in meters. Defaults to `0.0`.

  ### Returns

  * The distance to the geometric horizon in meters.

  ### Examples

      iex> Astro.Earth.horizon_distance(100.0)
      35716.06529280626

  """
  def horizon_distance(observer_elevation_m \\ 0.0) do
    # Distance to the geometric horizon in metres (standard formula).
    # approximation is d = sqrt(2 * R * h)  (without refraction, the pure geometric distance)
    # exact formula is d = √(h² + 2Rh)
    :math.sqrt(
      observer_elevation_m * observer_elevation_m + 2 * @earth_radius_m * observer_elevation_m
    )
  end

  @doc """
  Returns the mean [obliquity](https://en.wikipedia.org/wiki/Axial_tilt)
  of the [ecliptic](https://en.wikipedia.org/wiki/Ecliptic) at
  [epoch](https://en.wikipedia.org/wiki/Epoch_(astronomy)) J2000.0.

  Obliquity, or axial tilt, is the angle between the
  Earth's rotational axis and its orbital axis, which is
  the line perpendicular to its orbital plane.

  The rotational axis of Earth, for example, is the imaginary
  line that passes through both the North Pole and South Pole,
  whereas the Earth's orbital axis is the line perpendicular
  to the imaginary plane through which the Earth moves as it
  revolves around the Sun. The Earth's obliquity or axial tilt
  is the angle between these two lines.

  See [Astronomical Algorithms](https://www.amazon.com/dp/0943396611) Chapter 22.

  ### Returns

  * The mean obliquity as a float angle in degrees
    at j2000.

  ### Examples

      iex> Astro.Earth.obliquity_j2000()
      23.4397

  """
  @spec obliquity_j2000 :: Astro.angle()
  def obliquity_j2000 do
    @obliquity
  end

  @doc """
  Computes the IAU 2000B [nutation](https://en.wikipedia.org/wiki/Astronomical_nutation#:~:text=Earth's%20nutation,-Learn%20more&text=Nutation%20(N)%20of%20the%20Earth,spherical%20figure%20of%20the%20Earth.))
  in longitude and obliquity, and the IAU 2006 mean obliquity.

  IAU 2000B (McCarthy and Luzum 2003) is the 77 largest lunisolar terms
  of the IAU 2000A series, with fixed offsets for its planetary terms;
  it agrees with IAU 2000A to within a milliarcsecond between 1995 and
  2050. The mean obliquity is that of Capitaine et al. (2003), which
  belongs with the IAU 2006 precession. Both agree with Skyfield's to
  better than a microarcsecond.

  ### Arguments

  * `julian_century` is any astronomical Julian century such
    as returned from `Astro.Time.julian_centuries_from_julian_day/1`.

  ### Returns

  * `{delta_psi_rad, delta_eps_rad, eps0_rad}` representing
    the longitude, obliquity and mean obliquity.

  ### Examples

      iex> {_delta_psi, _delta_epsilon, mean_obliquity} = Astro.Earth.nutation(0.0)
      iex> Float.round(mean_obliquity * 180 / :math.pi(), 4)
      23.4393

  """
  @spec nutation(c :: Time.julian_centuries()) :: {float(), float(), float()}
  def nutation(c) do
    arguments = delaunay_arguments(c)
    {dpsi_units, deps_units} = nutation_sum(@nutation_terms, arguments, c, 0.0, 0.0)

    dpsi = dpsi_units * @tenth_microarcsec_to_rad + @planetary_offset_psi * @arcsec_to_rad
    deps = deps_units * @tenth_microarcsec_to_rad + @planetary_offset_eps * @arcsec_to_rad
    eps0 = Astro.Math.poly(c, @mean_obliquity) * @arcsec_to_rad

    {dpsi, deps, eps0}
  end

  defp delaunay_arguments(c) do
    {l, l_prime, f, d, om} = @delaunay_arguments

    {
      delaunay_argument(l, c),
      delaunay_argument(l_prime, c),
      delaunay_argument(f, c),
      delaunay_argument(d, c),
      delaunay_argument(om, c)
    }
  end

  defp delaunay_argument({at_j2000, rate}, c) do
    :math.fmod(at_j2000 + rate * c, @arcseconds_per_circle) * @arcsec_to_rad
  end

  # Sums the series by direct recursion, which avoids a closure call and an
  # accumulator tuple per term.
  defp nutation_sum([], _arguments, _c, acc_psi, acc_eps) do
    {acc_psi, acc_eps}
  end

  defp nutation_sum([term | rest], {l, l_prime, f, d, om} = arguments, c, acc_psi, acc_eps) do
    {nl, nl_prime, nf, nd, nom, a, a_t, a_cos, b, b_t, b_sin} = term
    arg = nl * l + nl_prime * l_prime + nf * f + nd * d + nom * om
    sin_arg = :math.sin(arg)
    cos_arg = :math.cos(arg)

    nutation_sum(
      rest,
      arguments,
      c,
      acc_psi + (a + a_t * c) * sin_arg + a_cos * cos_arg,
      acc_eps + (b + b_t * c) * cos_arg + b_sin * sin_arg
    )
  end

  @doc """
  Adjusts the solar elevation to account
  for the elevation of the requested location.

  ### Arguments

  * `elevation` is the observer's elevation in meters.

  ### Returns

  * The solar elevation angle adjusted for the observer's
    elevation.

  ### Examples

      iex> Astro.Earth.elevation_adjustment(100.0)
      0.32083954000053305

  """
  def elevation_adjustment(elevation) do
    :math.acos(earth_radius() / (earth_radius() + elevation / @meters_per_kilometer))
    |> to_degrees
  end

  @doc """
  Adjusts the solar elevation to be the apparent angle
  at sunrise if the requested angle is `:geometric`
  (or 90°).

  ### Arguments

  * `solar_elevation` is the requested solar elevation
    in degrees. It will be 90° for sunrise and sunset.

  * `elevation` is the observer's elevation in meters.

  ### Returns

  * The solar elevation angle adjusted for the observer's
    elevation and, when it is exactly 90.0 degrees, also for
    refraction and the solar radius.

  ### Examples

      iex> Astro.Earth.adjusted_solar_elevation(90.0, 100.0)
      91.15417287333386

      iex> Astro.Earth.adjusted_solar_elevation(96.0, 100.0)
      96.32083954000053

  """
  def adjusted_solar_elevation(@geometric_solar_elevation = solar_elevation, elevation) do
    solar_elevation + solar_radius() + refraction() + elevation_adjustment(elevation)
  end

  def adjusted_solar_elevation(solar_elevation, elevation) do
    solar_elevation + elevation_adjustment(elevation)
  end
end
