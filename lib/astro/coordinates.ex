defmodule Astro.Coordinates do
  @moduledoc """
  Coordinate transformations for high-precision lunar and solar
  position calculations.

  Provides:
  - Conversion of UTC `DateTime` to TDB seconds past J2000.0 (the time
    argument used by JPL ephemerides).
  - Conversion of TDB seconds back to UTC `DateTime`.
  - Rotation of ICRF/J2000 Cartesian coordinates to the true equator and
    equinox of date using the ICRS frame bias, the IAU 2006 precession
    and the IAU 2000B nutation.
  - Conversion of equatorial Cartesian to spherical (RA, Dec, distance).
  - Greenwich Apparent Sidereal Time (GAST) for the topocentric iteration.

  ## Time scale convention

  JPL ephemeris data is in TDB (Barycentric Dynamical Time). For the
  purpose of rise/set calculations, TDB ≈ TT to within 2 ms; this
  difference is negligible and TDB is treated as TT here.

  ΔT = TT − UTC varies over time; see `Astro.Time.delta_t/1` for the
  unified computation.

  ## Reference

  Frame bias: IERS Conventions (2010), eq. 5.21.
  Precession: IAU 2006, Capitaine et al. (2003), A&A 412, 567–586;
              IERS Conventions (2010), eq. 5.40.
  Nutation:   IAU 2000B, McCarthy and Luzum (2003); IERS Conventions (2010).
  GAST:       Meeus Ch.12 with equation of the equinoxes.

  """

  alias Astro.{Earth, Time}

  @jd_j2000 Time.jd_j2000()
  @seconds_per_day Time.seconds_per_day()
  @arcsec_per_deg Earth.arcsec_per_deg()

  # IAU 2006 precession angles ζA, θA and zA in arcseconds, as
  # polynomial coefficients in Julian centuries of TT from J2000.0
  # (Capitaine et al. 2003; IERS Conventions 2010, eq. 5.40).
  @zeta_a [2.650545, 2306.083227, 0.2988499, 0.01801828, -0.000005971, -0.0000003173]
  @theta_a [0.0, 2004.191903, -0.4294934, -0.04182264, -0.000007089, -0.0000001274]
  @z_a [-2.650545, 2306.077181, 1.0927348, 0.01826837, -0.000028596, -0.0000002904]

  # Frame bias from the ICRS to the mean equator and equinox of J2000.0
  # (IERS Conventions 2010, eq. 5.21): the offset of the equinox in right
  # ascension and the offsets of the pole, in radians.
  @bias_d_alpha -0.0146 / 3600.0 * :math.pi() / 180.0
  @bias_xi -0.016617 / 3600.0 * :math.pi() / 180.0
  @bias_eta -0.0068192 / 3600.0 * :math.pi() / 180.0

  # ── Time conversions ─────────────────────────────────────────────────────────

  @doc """
  Converts a moment to dynamical time (TDB seconds past J2000.0).

  Delegates to `Astro.Time.dynamical_time_from_moment/1`.

  ### Arguments

  * `moment` is a moment (fractional days since epoch).

  ### Returns

  * TDB seconds past J2000.0 as a float.

  ### Examples

      iex> Astro.Coordinates.dynamical_time_from_moment(Astro.Time.j2000()) |> Float.round(4)
      63.83

  """
  defdelegate dynamical_time_from_moment(moment), to: Astro.Time

  @doc """
  Converts dynamical time back to a moment.

  Delegates to `Astro.Time.dynamical_time_to_moment/1`.

  ### Arguments

  * `dynamical_time` is TDB seconds past J2000.0.

  ### Returns

  * A moment (fractional days since epoch) as a float.

  ### Examples

      iex> Astro.Coordinates.dynamical_time_to_moment(0.0) |> Float.round(6)
      730485.499261

  """
  defdelegate dynamical_time_to_moment(dynamical_time), to: Astro.Time

  @doc """
  Returns Julian centuries from J2000.0 for the given dynamical time.

  Delegates to `Astro.Time.julian_centuries_from_dynamical_time/1`.

  ### Arguments

  * `dynamical_time` is TDB seconds past J2000.0.

  ### Returns

  * Julian centuries from J2000.0 as a float.

  ### Examples

      iex> Astro.Coordinates.julian_centuries_from_dynamical_time(3_155_760_000.0)
      1.0

  """
  defdelegate julian_centuries_from_dynamical_time(dynamical_time), to: Astro.Time

  @doc false
  # The nutation in longitude and obliquity and the mean obliquity at a
  # dynamical time, as `Astro.Earth.nutation/1` returns them.
  @spec nutation(float()) :: {float(), float(), float()}
  def nutation(dynamical_time) do
    dynamical_time
    |> julian_centuries_from_dynamical_time()
    |> Earth.nutation()
  end

  # ── Frame bias, precession (IAU 2006) and nutation (IAU 2000B) ───────────────

  @doc """
  Rotates a J2000.0 ICRF Cartesian vector to the true equator
  and equinox of date, applying the frame bias, precession and nutation.

  The frame bias takes the ICRF to the mean equator and equinox of
  J2000.0, the precession matrix uses the IAU 2006 angles of Capitaine
  et al. (2003), and the nutation is IAU 2000B, via
  `Astro.Earth.nutation/1`.

  ### Arguments

  * `{x, y, z}` is a Cartesian position vector in the ICRF/J2000
    frame, in any consistent unit (typically kilometers).

  * `dynamical_time` is TDB seconds past J2000.0.

  ### Returns

  * `{x', y', z'}` in the true equator and equinox of date frame,
    in the same units as the input.

  ### Examples

      iex> {x, y, z} = Astro.Coordinates.icrf_to_true_equator({1.0, 0.0, 0.0}, 0.0)
      iex> {Float.round(x, 6), Float.round(y, 6), Float.round(z, 6)}
      {1.0, -6.2e-5, -2.7e-5}

  """
  @spec icrf_to_true_equator({float(), float(), float()}, float()) ::
          {float(), float(), float()}
  def icrf_to_true_equator({x, y, z}, dynamical_time) do
    t = julian_centuries_from_dynamical_time(dynamical_time)
    icrf_to_true_equator({x, y, z}, dynamical_time, Earth.nutation(t))
  end

  @doc false
  # As `icrf_to_true_equator/2`, with the nutation at `dynamical_time`
  # already found, so a caller rotating on to the ecliptic computes it once.
  @spec icrf_to_true_equator(
          {float(), float(), float()},
          float(),
          {float(), float(), float()}
        ) :: {float(), float(), float()}
  def icrf_to_true_equator({x, y, z}, dynamical_time, nutation) do
    t = julian_centuries_from_dynamical_time(dynamical_time)

    # IAU 2006 precession angles from J2000.0, arcseconds to radians.
    zeta_a = arcsec_to_rad(Astro.Math.poly(t, @zeta_a))
    theta_a = arcsec_to_rad(Astro.Math.poly(t, @theta_a))
    z_a = arcsec_to_rad(Astro.Math.poly(t, @z_a))

    # Frame bias B, to first order in its milliarcsecond angles.
    {xb, yb, zb} = frame_bias({x, y, z})

    # Precession matrix P (Meeus Ch.21) in standard math convention:
    # P = Rz(zA) · Ry(-θA) · Rz(ζA)
    {x1, y1, z1} = rot_z({xb, yb, zb}, zeta_a)
    {x2, y2, z2} = rot_y({x1, y1, z1}, -theta_a)
    {x3, y3, z3} = rot_z({x2, y2, z2}, z_a)

    # Nutation
    {d_psi, d_eps, eps0} = nutation
    # true obliquity (radians)
    eps = eps0 + d_eps

    # Nutation N = R1(-ε) · R3(-Δψ) · R1(ε0) in astronomy convention, which
    # is Rx(ε) · Rz(Δψ) · Rx(-ε0) in standard math convention.
    {x4, y4, z4} = rot_x({x3, y3, z3}, -eps0)
    {x5, y5, z5} = rot_z({x4, y4, z4}, d_psi)
    {x6, y6, z6} = rot_x({x5, y5, z5}, eps)

    {x6, y6, z6}
  end

  defp frame_bias({x, y, z}) do
    {
      x + @bias_d_alpha * y - @bias_xi * z,
      -@bias_d_alpha * x + y - @bias_eta * z,
      @bias_xi * x + @bias_eta * y + z
    }
  end

  # ── Spherical coordinates ────────────────────────────────────────────────────

  @doc """
  Converts equatorial Cartesian coordinates to spherical coordinates.

  ### Arguments

  * `{x, y, z}` is an equatorial Cartesian position vector in
    kilometers.

  ### Returns

  * `{ra_deg, dec_deg, distance_km}` where right ascension is
    in degrees in the range [0, 360), declination is in degrees
    in the range [-90, 90], and distance is in kilometers.

  ### Examples

      iex> Astro.Coordinates.cartesian_to_spherical({1.0, 1.0, 0.0})
      {45.0, 0.0, 1.4142135623730951}

  """
  @spec cartesian_to_spherical({float(), float(), float()}) ::
          {float(), float(), float()}
  def cartesian_to_spherical({x, y, z}) do
    dist = :math.sqrt(x * x + y * y + z * z)
    dec_rad = :math.asin(z / dist)
    ra_rad = :math.atan2(y, x)
    ra_deg = ra_rad * 180.0 / :math.pi()
    ra_deg = if ra_deg < 0.0, do: ra_deg + 360.0, else: ra_deg
    dec_deg = dec_rad * 180.0 / :math.pi()
    {ra_deg, dec_deg, dist}
  end

  # ── Greenwich Apparent Sidereal Time ─────────────────────────────────────────

  @doc """
  Computes Greenwich Apparent Sidereal Time (GAST) in degrees.

  GMST is computed from UT1 (≈ UTC) using Meeus equation 12.4,
  then corrected by the equation of the equinoxes (Δψ · cos ε)
  to obtain GAST.

  ### Arguments

  * `dynamical_time` is TDB seconds past J2000.0. ΔT is
    subtracted internally to recover UT1 for the sidereal
    rotation rate.

  ### Returns

  * GAST in degrees, normalized to the range [0, 360).

  ### Examples

      iex> Astro.Coordinates.gast(0.0) |> Float.round(4)
      280.1904

  """
  @spec gast(float()) :: float()
  def gast(dynamical_time) do
    gast(dynamical_time, nutation(dynamical_time))
  end

  @doc false
  # As `gast/1`, with the nutation at or near `dynamical_time` already found,
  # so that a search can find it once for the span it samples.
  @spec gast(float(), {float(), float(), float()}) :: float()
  def gast(dynamical_time, nutation) do
    # GMST must be computed from UT1 (≈ UTC), not TDB.
    # dynamical_time is TDB seconds past J2000.0; subtract ΔT to recover UTC seconds.
    jd_tt = dynamical_time / @seconds_per_day + @jd_j2000
    year = 2000.0 + (jd_tt - @jd_j2000) / 365.25
    dt = Astro.Time.delta_t(year)
    jd_utc = (dynamical_time - dt) / @seconds_per_day + @jd_j2000

    # Julian centuries in UT1 — for the quadratic/cubic polynomial terms.
    t_ut = (jd_utc - @jd_j2000) / 36_525.0

    # Greenwich Mean Sidereal Time (degrees), Meeus eq 12.4.
    # The sidereal rotation rate 360.98564736629°/day must multiply elapsed
    # UT1 days, not TDB days. Using TDB here introduces a fixed 0.289° error
    # (= 360.986 × ΔT/86400) equivalent to ~1.15 minutes in rise/set time.
    gmst =
      280.46061837 +
        360.98564736629 * (jd_utc - @jd_j2000) +
        0.000387933 * t_ut * t_ut -
        t_ut * t_ut * t_ut / 38_710_000.0

    gmst = :math.fmod(gmst, 360.0)
    gmst = if gmst < 0.0, do: gmst + 360.0, else: gmst

    # Equation of the equinoxes: Δψ · cos(ε), converted to degrees.
    {dpsi, _deps, eps0} = nutation
    eq_eq = dpsi * :math.cos(eps0) * 180.0 / :math.pi()

    gast = gmst + eq_eq
    gast = :math.fmod(gast, 360.0)
    if gast < 0.0, do: gast + 360.0, else: gast
  end

  # ── Equatorial to ecliptic ────────────────────────────────────────────────────

  @doc """
  Rotates a true-equator-of-date Cartesian vector to the ecliptic
  of date by reversing the obliquity rotation.

  The rotation is Rx(ε) where ε is the true obliquity (mean obliquity
  + nutation in obliquity) from `Astro.Earth.nutation/1`.

  ### Arguments

  * `{x, y, z}` is a Cartesian position vector in the true equator
    and equinox of date frame, in any consistent unit (typically
    kilometers).

  * `dynamical_time` is TDB seconds past J2000.0.

  ### Returns

  * `{x_ecl, y_ecl, z_ecl}` in the ecliptic of date frame,
    in the same units as the input.

  ### Examples

      iex> {x, y, z} = Astro.Coordinates.true_equator_to_ecliptic({1.0, 0.0, 0.0}, 0.0)
      iex> {Float.round(x, 6), Float.round(y, 6), Float.round(z, 6)}
      {1.0, 0.0, 0.0}

  """
  @spec true_equator_to_ecliptic({float(), float(), float()}, float()) ::
          {float(), float(), float()}
  def true_equator_to_ecliptic({x, y, z}, dynamical_time) do
    t = julian_centuries_from_dynamical_time(dynamical_time)
    true_equator_to_ecliptic({x, y, z}, dynamical_time, Earth.nutation(t))
  end

  @doc false
  # As `true_equator_to_ecliptic/2`, with the nutation at `dynamical_time`
  # already found.
  @spec true_equator_to_ecliptic(
          {float(), float(), float()},
          float(),
          {float(), float(), float()}
        ) :: {float(), float(), float()}
  def true_equator_to_ecliptic({x, y, z}, _dynamical_time, {_d_psi, d_eps, eps0}) do
    eps = eps0 + d_eps
    rot_x({x, y, z}, -eps)
  end

  @doc """
  Converts ecliptic Cartesian coordinates to spherical coordinates.

  ### Arguments

  * `{x, y, z}` is an ecliptic Cartesian position vector in
    kilometers.

  ### Returns

  * `{longitude_deg, latitude_deg, distance_km}` where longitude
    is in degrees in the range [0, 360), latitude is in degrees
    in the range [-90, 90], and distance is in kilometers.

  ### Examples

      iex> Astro.Coordinates.cartesian_to_ecliptic_spherical({1.0, 1.0, 0.0})
      {45.0, 0.0, 1.4142135623730951}

  """
  @spec cartesian_to_ecliptic_spherical({float(), float(), float()}) ::
          {float(), float(), float()}
  def cartesian_to_ecliptic_spherical({x, y, z}) do
    dist = :math.sqrt(x * x + y * y + z * z)
    lat_rad = :math.asin(z / dist)
    lng_rad = :math.atan2(y, x)
    lng_deg = lng_rad * 180.0 / :math.pi()
    lng_deg = if lng_deg < 0.0, do: lng_deg + 360.0, else: lng_deg
    lat_deg = lat_rad * 180.0 / :math.pi()
    {lng_deg, lat_deg, dist}
  end

  # ── Ecliptic to equatorial ───────────────────────────────────────────────────

  @doc """
  Converts ecliptic longitude and latitude to right ascension and
  declination.

  The ecliptic is tilted against the equator by the obliquity, so the
  conversion is a rotation about the line of the equinoxes (Meeus,
  *Astronomical Algorithms*, equations 13.3 and 13.4). Use the true
  obliquity, the mean obliquity plus the nutation in obliquity from
  `Astro.Earth.nutation/1`, for apparent positions.

  ### Arguments

  * `longitude` is the ecliptic longitude in degrees.

  * `latitude` is the ecliptic latitude in degrees.

  * `obliquity` is the obliquity of the ecliptic in degrees.

  ### Returns

  * `{right_ascension, declination}` in degrees, with right ascension in
    the range 0 to 360.

  ### Examples

  Meeus, *Astronomical Algorithms*, example 13.a (Pollux):

      iex> {right_ascension, declination} =
      ...>   Astro.Coordinates.ecliptic_to_equatorial(113.215630, 6.684170, 23.4392911)
      iex> {Float.round(right_ascension, 6), Float.round(declination, 6)}
      {116.328943, 28.026183}

  """
  @doc since: "2.10.0"
  @spec ecliptic_to_equatorial(Astro.angle(), Astro.angle(), Astro.angle()) ::
          {Astro.angle(), Astro.angle()}
  def ecliptic_to_equatorial(longitude, latitude, obliquity) do
    lambda = to_radians(longitude)
    beta = to_radians(latitude)
    epsilon = to_radians(obliquity)

    right_ascension =
      :math.atan2(
        :math.sin(lambda) * :math.cos(epsilon) - :math.tan(beta) * :math.sin(epsilon),
        :math.cos(lambda)
      )

    declination =
      :math.asin(
        :math.sin(beta) * :math.cos(epsilon) +
          :math.cos(beta) * :math.sin(epsilon) * :math.sin(lambda)
      )

    {Astro.Math.mod(to_degrees(right_ascension), 360.0), to_degrees(declination)}
  end

  defp to_radians(degrees) do
    degrees * :math.pi() / 180.0
  end

  defp to_degrees(radians) do
    radians * 180.0 / :math.pi()
  end

  # ── Rotation helpers ─────────────────────────────────────────────────────────

  # Right-handed rotation about the X axis by angle `a` (radians).
  # Rx(a) = [[1,0,0],[0,cos,-sin],[0,sin,cos]]
  defp rot_x({x, y, z}, a) do
    ca = :math.cos(a)
    sa = :math.sin(a)
    {x, ca * y - sa * z, sa * y + ca * z}
  end

  # Right-handed rotation about the Y axis by angle `a` (radians).
  # Ry(a) = [[cos,0,sin],[0,1,0],[-sin,0,cos]]
  defp rot_y({x, y, z}, a) do
    ca = :math.cos(a)
    sa = :math.sin(a)
    {ca * x + sa * z, y, -sa * x + ca * z}
  end

  # Right-handed rotation about the Z axis by angle `a` (radians).
  # Rz(a) = [[cos,-sin,0],[sin,cos,0],[0,0,1]]
  defp rot_z({x, y, z}, a) do
    ca = :math.cos(a)
    sa = :math.sin(a)
    {ca * x - sa * y, sa * x + ca * y, z}
  end

  defp arcsec_to_rad(arcsec) do
    arcsec / @arcsec_per_deg * :math.pi() / 180.0
  end
end
