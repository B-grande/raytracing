# From a camera ray to a pixel

The model uses a static observer outside a nonrotating black hole. Set $r_s=2GM/c^2$ and measure lengths in units of $r_s$. In the code, $R$ is the observer radius and $r$ is the emission radius. The default mass is $10^9$ solar masses and the accretion rate is $5\times 10^{-4}$ solar masses per year. These values are illustrative.

## 1. Trace a null geodesic

Spherical symmetry fixes each ray in a plane. Let $u=1/r$ and let $\phi$ be the angle swept in that plane. For an inward ray at local angle $\alpha$ to the radial direction, the dimensionless impact parameter and initial conditions are

$$
b=\frac{R\sin\alpha}{\sqrt{1-1/R}},\qquad
u(0)=\frac{1}{R},\qquad u'(0)=\frac{\cos\alpha}{b}.
$$

The radial ray is handled separately. For $b>0$, the null condition gives an invariant and an equation that stays regular at the turning point.

$$
(u')^2+u^2(1-u)=\frac{1}{b^2},\qquad
u''=\frac{3}{2}u^2-u.
$$

In [physics.hpp](include/physics.hpp), `stepRK4` integrates this equation. The circular photon orbit is at $r=3/2$, with critical impact parameter $b_c=3\sqrt{3}/2$. Near that value a small change in viewing direction can change the number of times the ray goes around the hole.

`propagate` advances in steps of $\min(0.075, 0.24 b)$ radians. The ray crosses the disk plane every $\pi$ radians after the first crossing. Cubic Hermite interpolation estimates $u$ there. The first hit between $3$ and $24$ Schwarzschild radii terminates the ray, even if the ray would otherwise enter the horizon. The outer radius is a chosen truncation. It produces a sharp occultation boundary where the cool foreground disk blocks the lower image.

A ray reaching $u=1$ hits the horizon. A ray reaching $u=0$ escapes. Unresolved paths after 256 steps have their own status and display as black. The grid mode shows escape directions instead of disk emission.

## 2. Compute the disk flux

The disk has zero torque at the innermost stable circular orbit, $r=3$. The Schwarzschild form of the [Page–Thorne flux](https://doi.org/10.1086/152990) uses $x=\sqrt{2r}$ and

$$
Q(x)=\int_{\sqrt{6}}^x \frac{s^2-6}{s^2-3}\,ds
=x-\sqrt{6}-\frac{\sqrt{3}}{2}
\ln\left(\frac{(x-\sqrt{3})(\sqrt{6}+\sqrt{3})}{(x+\sqrt{3})(\sqrt{6}-\sqrt{3})}\right).
$$

With $M$ in kilograms and $\dot M$ in kilograms per second, flux from one face in watts per square metre and the local effective temperature in kelvin are

$$
F=\frac{3c^6\dot M}{8\pi G^2M^2}
\frac{Q(x)}{x^5(x^2-3)},\qquad
T_{\rm eff}=\left(\frac{F}{\sigma}\right)^{1/4}.
$$

`diskFlux` combines the constants and unit conversions for solar masses and Julian years. To avoid cancellation near the inner edge, `torqueIntegral` uses a fourth-order series for $x-\sqrt{6}<0.02$. The tests compare the analytic result with independent numerical integration using the radius $2r$ in gravitational units.

## 3. Transfer the radiation

The gas moves on circular orbits. For the **backward** ray, $L$ is the signed axial angular momentum per unit energy in units of $r_s$. In geometric units the orbital frequency and observed-to-emitted frequency ratio are

$$
\Omega=\sqrt{\frac{1}{2r^3}},\qquad
g=\frac{\sqrt{(1-3/(2r))/(1-1/R)}}{1+\Omega L}.
$$

The plus sign follows from the backward ray convention. The denominator gives the approaching and receding sides different brightness. The finite observer radius enters the numerator. See [Luminet (1979)](https://is.muni.cz/el/sci/jaro2019/F9145/um/luminet_1979.pdf) for the distant-observer geometry and disk images.

Specific intensity obeys $I_\nu/\nu^3=\mathrm{constant}$ along a vacuum ray. For an isotropically emitting blackbody this gives

$$
T_{\rm obs}=gT_{\rm eff},\qquad I_{\rm bol,obs}=g^4F/\pi,\qquad
B_\lambda(T)=\frac{2hc^2}{\lambda^5}\frac{1}{\exp(hc/(\lambda k_BT))-1}.
$$

## 4. Map radiation to the display

[Camera sampling](include/camera.hpp) uses the ratio $B_\lambda(T_{\rm obs})/B_\lambda(6500\,\mathrm K)$ at 610, 550 and 460 nm. This is a three-band approximation to visible color. Bolometric mode instead divides observed intensity by $\sigma(6500\,\mathrm K)^4/\pi$ and displays gray.

The default integrates four subpixel rays, rising to sixteen near the critical impact parameter. After averaging, exposure multiplies each band by $2^{\rm EV}$. The display maps that value $z$ to $z/(1+z)$ and applies sRGB encoding. These last steps affect the picture only. For quantitative work, use `diskFlux`, `frequencyRatio` and `bolometricIntensity` before display mapping.

The disk is optically thick, infinitely thin, and time independent. The model omits spin, scattering, magnetic fields, returning radiation, and gas dynamics. Mass and accretion rate can be varied beyond the regime in which a thin disk is a good approximation.
