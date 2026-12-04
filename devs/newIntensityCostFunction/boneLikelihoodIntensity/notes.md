# Bone-likelihood map: implementation notes

Implementation reference for the bone-likelihood intensity term. Background, figures and an
interactive demo are in [`boneLikelihoodMap.html`](boneLikelihoodMap.html); keep both files in sync.

**Status (2026-12-04):** implemented in dev, Stages 0–4, in [`implementation/`](implementation/README.md)
(map function, cost, validator, synthetic tests and one demo per stage, all inside `devs/`). Not yet
moved to `functions/` or registered. The m05 results of the dev version are under Evidence so far.
Earlier design checks on m05 used stand-ins (column profiles, a map without `S`, the marker pose). The reflection
score `R` now uses a Gaussian along depth with a fixed, measured echo thickness. Open choice O3
(uneven bone brightness) now has a proposed answer: incidence weighting of the sample points
(see Design history). Reach (O2) is decided: blur the map and rescale it per image. The tissue
level (O1) is decided: it follows from $b$, $p$, $h$ and $L$, so it adds no setting. O3a is
decided: keep the 30° facing cut and use a steep incidence weight. O3b is decided: keep the
weighted mean per plane (divide by the sum of the weights), every plane counting equally. O3c is
decided: keep the shape $w = c^n$ and sweep $n \in \{0, 14, 24\}$, default 14. With that, all of O3
is decided. O4 is decided: a stand-alone cost model named `intensityBoneLikelihood`; no combined
model with P-IMLOP for now. O5 is decided: $h = 0.4$ mm, measured on m05. All open choices are now
decided; only hyperparameter values ($\sigma_r$, $n$, $g$, $L$) are left to sweeps.

## Idea in one paragraph

For every pixel of every ultrasound image, compute a score in [0, 1] for how much it looks like a
bone surface: bright here (reflection score `R`) and empty in the same column just below
(nothing-below score `S`). Their product is the bone-likelihood map `B`. The map depends only on
the image, so it is computed once during preparation. The cost reads `B` along the predicted
probe-facing bone lines, exactly where `cost_intensityLine` reads blurred brightness today.
Each sample point is weighted by how squarely the beam hits the predicted bone surface there
(incidence weighting), because a tilted bone surface sends its echo away from the probe and looks
dim even at the correct pose. No segmentation output is used anywhere.

## Notation

| Symbol | Meaning | Unit |
|---|---|---|
| $I(u,v)$ | Image brightness; column $u$, row $v$ (row grows with depth). Code: `plane.image(u, v)`, stored `[column, row]` | 0–255 |
| $N_v$, $\Delta_v$ | Number of rows; pixel height $H / N_v$ | –, mm |
| $b$, $p$ | Background and echo peak levels of one image | 0–255 |
| $t$ | Tissue level: mean window brightness that counts as "a full echo below", $t = b + (p - b)\,h/L$ (see Tissue level) | 0–255 |
| $h$ | Bone echo thickness along depth, measured on our images (width at half height); 0.4 mm on m05 | mm |
| $\sigma_d$ | Standard deviation of the depth Gaussian in $R$, $\sigma_d = h/\sqrt{2\pi} \approx h/2.5$ | mm |
| $\sigma_r$ | Standard deviation of the 2D reach blur applied to $B$ (see Reach) | mm |
| $j$, $k_j$ | Row offset in the depth average (0 = the pixel itself, + = deeper); Gaussian weight of that row | rows, – |
| $T$, $\tau$ | Thickness along depth of a bone band; of a thin layer line (examples only) | mm |
| $g$, $L$, $L_{\min}$ | Gap below the pixel, window length, shortest usable window | mm |
| $\mathbf{n}_f$ | Outward unit normal of mesh face $f$ at the candidate pose | – |
| $\mathbf{e}_y$ | Unit image depth axis in 3D (`plane.ey`); the beam direction for a linear probe | – |
| $c$ | Incidence: $c = \mathbf{n}_f \cdot (-\mathbf{e}_y)$, the cosine of the angle between the surface normal and the direction back to the probe | – |
| $n$ | Incidence weight exponent; weight $w = c^{\,n}$ | – |

Beam direction is assumed along $+v$ (image columns, linear probe).
$\operatorname{clip}(x) = \min(1, \max(0, x))$.

## Equations

Reflection score: a Gaussian average along depth only (same column, nothing sideways), then a
rescale from background to echo peak:

$$\bar I(u,v) = \frac{\sum_{j} k_j\, I(u, v+j)}{\sum_{j} k_j}, \qquad
k_j = \exp\!\left(-\frac{(j\,\Delta_v)^2}{2\sigma_d^2}\right), \qquad \sigma_d = \frac{h}{\sqrt{2\pi}}$$

$$R(u,v) = \operatorname{clip}\!\left(\frac{\bar I(u,v) - b}{p - b}\right)$$

$j$ is a whole-number row offset ($0$ = the pixel itself, $+1$ = one row deeper) and $k_j$ its
Gaussian weight. The sums run over rows with $|j\,\Delta_v| \le 3\sigma_d$ that lie inside the image, so the top and
bottom edges are not darkened. This is exactly `blurWithGaussian` in `smoothUltrasoundImages.m`
with sigma along the image width set to 0 and sigma along the height set to $\sigma_d / \Delta_v$.

Why $\sigma_d = h/\sqrt{2\pi}$: a thin line of thickness $\tau \ll \sigma_d$ then gets the peak score
$R \approx \tau/h$, the same as with a box average of height $h$. A band of thickness $T$ peaks at
$R = \operatorname{erf}\!\bigl(T / (2\sqrt{2}\,\sigma_d)\bigr)$: about 0.8 at $T = h$ and about 1 at $T \ge 2h$.

Nothing-below score, with window rows
$\mathcal{W}(u,v) = \{\, v' \in \{1,\dots,N_v\} : g < (v'-v)\Delta_v \le g + L \,\}$:

$$\mu(u,v) = \frac{1}{|\mathcal{W}|}\sum_{v' \in \mathcal{W}} I(u, v'), \qquad
S(u,v) = \begin{cases}
\operatorname{clip}\!\left(1 - \dfrac{\mu(u,v) - b}{t - b}\right) & |\mathcal{W}|\,\Delta_v \ge L_{\min} \\
1 & \text{otherwise}
\end{cases}$$

Bone-likelihood, element-wise (`B = R .* S`, same size as the image):

$$B(u,v) = R(u,v)\, S(u,v)$$

Cost, using the same sample points $\mathbf{s}_{im}$ as `cost_intensityLine` (every
`sampleSpacingMm` along the probe-facing intersection segments of plane $i$; a plane with no
visible bone contributes 0), with an incidence-weighted mean per plane:

$$C_B = 1 - \frac{1}{N_{\text{planes}}}\sum_{i=1}^{N_{\text{planes}}}
\frac{\sum_{m=1}^{M_i} w_{im}\,\hat B_i(\mathbf{s}_{im})}{\sum_{m=1}^{M_i} w_{im}},
\qquad w_{im} = c_{im}^{\,n}$$

where $\hat B_i$ is $B_i$ after the reach step (see Reach below) and $c_{im}$ is the incidence
of the mesh face that sample point $\mathbf{s}_{im}$ lies on (see Incidence weighting). With
$n = 0$ every weight is 1 and the inner sum is the plain mean $\frac{1}{M_i}\sum_m \hat B_i$.
Read $\hat B_i$ with `interp2` exactly as `cost_intensityLine` reads the blurred image (same
mm-to-pixel conversion and edge clamping).

## Relation to the current intensity term

`R` on its own is the current `cost_intensityLine` smoothing with different settings, not a new
idea. The new parts of this term are the nothing-below score `S` and the reach step (O2).

| Step | Smoothing | Normalization | What it adds |
|---|---|---|---|
| Current `cost_intensityLine` | Gaussian in both directions, $\sigma$ = 1.5–5 mm, sized for reach | ÷ 255 | – |
| `R` | Gaussian along depth only, $\sigma_d$ from the echo thickness $h$ | $(\bar I - b)/(p - b)$, clipped | Thick echoes score higher than thin lines; full 0–1 range |
| `B = R .* S` | as `R` | as `R` | Nothing-below clue |

The current term uses one $\sigma$ for two jobs that pull in opposite directions: reach (needs a
large $\sigma$) and telling thick echoes from thin lines (needs $\sigma_d \approx h/2.5$). A large
$\sigma$ dilutes the bone too, which is why the term barely changes during a run. `R` keeps only the
second job; reach is handled separately (O2).

## Reach (answer to O2)

**Problem.** $B$ is sharp: high only on the bone band, about 0 elsewhere. Read directly, a predicted
line a few mm off the bone reads 0 at every nearby pose, so the cost is flat and the optimizer gets
no hint which way to move.

**Answer.** Blur each map with a 2D Gaussian of width $\sigma_r$ (`reachSigmaMm`) and divide it by
its own maximum:

$$\hat B_i = \frac{G_{\sigma_r} * B_i}{\max\,(G_{\sigma_r} * B_i)}$$

The blur gives the pull from a distance; the rescale brings the bone peak back to 1, so the full
0–1 range is used (plain blurring of the current term caps the peak near 0.24). It is computed once
per image during preparation, together with $B$, so it adds nothing per pose. $\sigma_r = 0$ means
no reach step ($\hat B = B$), the "off" value for comparisons. Reuse `blurWithGaussian` as for $R$.

**Why it uses no recognition.** Both steps are filters applied the same way to every image. No pixel
is labelled bone or not-bone. The maximum is a per-image statistic, like $b$ and $p$, not a decision
about any pixel.

**Rejected: a distance-based score** $\tfrac12 (d/\sigma)^2$ with a cap, where $d$ is the distance from
a sample point to the nearest bone-like pixel. Measuring $d$ needs a target, and deciding which
pixels are "bone-like" is recognition (a segmentation step), even in a soft, $B$-weighted form. That
breaks the rule that the term uses image intensity and filters only. Its one advantage, being in
the same unit as the P-IMLOP position term, is left to the weighting of a combined model, if one
is made later (O4: stand-alone for now).

## Tissue level (answer to O1)

**Problem.** $S$ needs a level $t$ at which the window below a pixel counts as "clearly something
there". Tissue cannot be told from bone by brightness alone: a tissue line can be as bright as
bone. Any rule must also use no segmentation and no per-image tuning.

**Split of jobs.** Brightness and thickness are the job of $R$: it averages over the echo
thickness $h$, so a thin tissue line scores lower than a thick bone band of the same brightness.
$S$ only has to notice that a real echo lies below. The case that matters most is a tissue line
above the bone, whose window contains the bone echo itself. (Correction after the O5 measurement:
on m05 the bone echo is no thicker than other bright lines of the same brightness; it only looks
thicker because it saturates. So on this probe $R$ separates by brightness, and telling bone from
layer lines rests mostly on $S$, which does that well; see Echo thickness.)

**Answer.** Set $t$ to the mean the window has when it holds exactly one full echo of thickness
$h$ and peak $p$ on background $b$:

$$t = b + (p - b)\,\frac{h}{L}
\qquad\Longleftrightarrow\qquad
\frac{t - b}{p - b} = \frac{h}{L}$$

- One full echo in the window gives $S \approx 0$ ("a real echo below, not the bone surface").
- Faint speckle below lowers $S$ only partly, so noise or weak tissue under the bone does not
  wipe out its score. This also makes trailing echoes less harmful than with a low $t$.
- No new setting: $b$ and $p$ are per-image statistics, $h$ is measured once (O5) and $L$ is
  already a setting. No pixel is classified, so it stays filters only.

**Values** with the starting window $L = 6$ mm: $(t-b)/(p-b) = h/L \approx 0.067$ for the measured
$h = 0.4$ mm (O5). $L$ is a hyperparameter, so the fraction changes with it in a sweep. An earlier
sanity range of 0.1–0.4 was a guess and is dropped: the m05 check (section Echo thickness) shows
that at about 0.067 $S$ still separates bone echoes (median $S$ 0.99 with a 3 mm gap) from other
bright lines above them (median 0.00).

**Not solved by any pixel filter.** Bright, thick tissue with nothing below looks like bone to
both $R$ and $S$. Only the pose can separate that case: the predicted line has the bone's shape,
and incidence weighting favours where the bone should be bright.

**Rejected: a percentile of the pixels above background.** It needs a choice of percentile that
has no physical meaning, it is sensitive when tissue is only a few grey levels above background
(16–31 against 16 in the September tibia images), and it tries to describe "typical tissue",
which is not what $S$ needs.

## Echo thickness (answer to O5)

**Question.** How thick is the bone echo along depth in our images? $h$ sets $\sigma_d$ in $R$ and the
tissue level $t$ in $S$.

**Method** (`measureBoneEchoThickness.m` in this folder, 2026-12-04), replacing the earlier plan of
a person picking profiles by hand:

- Data: m05 export `validSnapshots_20261130_124456.mat` at the marker-based bone pose. No
  segmentation, no coarse registration.
- Per image column, the shallowest predicted surface point; the echo peak is the brightest pixel
  within ±3 mm of it (the echo sits about 1 mm off the prediction). Echoes whose peak rises less
  than $0.3\,(p - b)$ above $b$ are skipped.
- Width where the brightness is above half height, $b + (\text{peak} - b)/2$, with linear
  interpolation, on the stored image (clipping included, because $R$ reads the stored image).
- $h$ from points where the surface faces the beam within 10° ($c \approx 1$).

**Results.**

| | Points | Median width | IQR |
|---|---|---|---|
| Femur | 875 | 0.40 mm | 0.29–0.51 |
| Tibia | 1288 | 0.45 mm | 0.36–0.52 |
| All | 2163 | 0.43 mm | 0.33–0.52 |

- Femur and tibia differ by less than their spread, so one value serves both.
- The width does not grow with tilt over 0–30°: an echo this thin barely widens on a sloped surface.
- Clipping widens it: saturated echoes 0.47 mm, unsaturated 0.30 mm (66% of the square points are
  clipped).
- 24% of the bone echoes have a second rise above half height within 3 mm below them (trailing
  echoes).
- **Bone versus other bright lines.** Bright lines at least 3 mm above the bone in the same columns
  measure 0.27 mm against 0.42 mm for bone, but at matched peak brightness the widths are the same
  (0.28 / 0.27 mm at 100–150, 0.32 / 0.34 at 150–200, 0.35 / 0.31 at 200–250). The bone only looks
  thicker because it saturates (56% clipped, other lines 0%; median peak 253 against 94). On this
  probe the thickness clue of $R$ therefore adds nothing beyond brightness.
- **$S$ with $h = 0.4$ mm** ($t$ by the O1 rule, $L = 6$ mm), per column profile:

  | Gap $g$ | Bone: median $S$ (share > 0.5) | Other lines: median $S$ (share > 0.5) |
  |---|---|---|
  | 1 mm | 0.77 (83%) | 0.00 (11%) |
  | 3 mm | 0.99 (100%) | 0.00 (9%) |

**Decision.** $h = 0.4$ mm (`boneEchoThicknessMm`, the measured median rounded), one value for both
bones. Then $\sigma_d = h/\sqrt{2\pi} \approx 0.16$ mm (about 3 pixels), so $R$ is close to the
rescaled image brightness, and $t$ sits at $b + 0.067\,(p - b)$ for the starting $L = 6$ mm. Rerun the script when the probe or
scanner settings change. Two consequences: telling bone from layer lines rests mostly on $S$, which
does it well on m05; and $g = 3$ mm is a good starting value for the gap, because of the trailing
echoes.

**Caveats.** One session, at the marker pose (about 1 mm off the echo). The "other lines" are only
those at least 3 mm above the bone that pass the same contrast rule. The $S$ check reads single
column profiles, not the full map read by the cost.

## Incidence weighting (answer to O3)

**Problem.** Bone reflects sound like a mirror. Where the beam hits the surface squarely, the echo
returns to the probe and looks bright; where the surface is tilted, most of the echo bounces away
and the bone looks dim or vanishes (dim stretches between saturated spots in the phantom tibia
image). A plain mean along the predicted line then stays low even at the correct pose, because the
tilted parts drag it down. `R` and `S` cannot fix this: they describe the image, and a dim stretch
is dim in the image.

**Idea.** Count each sample point by how bright we expect the bone to be there. Points where the
predicted surface faces the probe squarely count fully; points on tilted surface count less.
`R` and `S` decide what value is read at a point; the weight decides how much that point counts.

**How $c$ is computed.** Nothing new is needed. The geometry step of the current intensity cost
already computes it for every candidate pose:

1. `meshPlaneIntersectionPixels` cuts the mesh with the plane and records, for every segment, the
   mesh face it came from (`segmentFaceIdx`).
2. `selectProbeFacingIntersectionSegments` computes the outward unit normal of every face
   (`computeOutwardFaceNormals`: cross product of two triangle edges, normalized, flipped as a
   whole if most of the area points toward the mesh centre) and, for every segment,
   `segmentFacingScore = dot(faceNormal, -plane.ey)`. This is $c$. Segments with
   $c \ge \cos(\texttt{normalFacingToleranceDeg})$ are kept as probe-facing.
3. `computeProbeFacingPixelsForPose` stores both `segmentFacingScore` and `probeFacingSegmentMask`
   per plane in `poseEvaluation`. So $c$ of the kept segments is
   `segmentFacingScore(probeFacingSegmentMask)`, in the same order as `probeFacingSegmentsUV`.

A segment lies on one flat triangle, so $c$ is constant along it, and every sample point placed on
that segment gets that segment's $c$.

**Independence.** The normals come from the intensity cost's own geometry step
(`functions/2D3Dintersection/`), not from the P-IMLOP model (`data.extra.pimlop.PsiCT.faceNormals`),
and no segmentation output is read. The term stays independent of P-IMLOP.

**Cost per pose.** The weight depends on the pose, as it should: the bone's tilt toward the beam
changes when the bone moves. But $c$ is computed for every pose already (the facing filter needs
it), so the only extra work is $c^n$ and a weighted instead of a plain mean.

**Relation to the facing filter.** `normalFacingToleranceDeg` is the hard version of the same idea
(weight 1 inside the tolerance, 0 outside). Incidence weighting is the soft version: within the
tolerance, weight falls smoothly with the angle. Both act together; see O3a.

**Why a weighted mean, not a weighted sum.** Dividing by $\sum_m w_{im}$ keeps each plane's evidence
in [0, 1] and stops the optimizer from lowering the cost just by turning the bone so that fewer
points have high weight. It also cancels the overall size of the weights, so turning the bone to
make all points face the probe more squarely does not by itself change the cost (see O3b).

## Brightness against incidence (measured, for O3a and O3c)

**Question.** How fast does the bone echo fade as the surface tilts away from the beam? That
sets how steep the weight $w = c^n$ must be.

**Method** (`measureBrightnessVsIncidence.m` in this folder, 2026-12-04):

- Data: m05 export `validSnapshots_20261130_124456.mat` at the marker-based bone pose
  (`validBonePoses`). No segmentation, no coarse registration.
- Points: every predicted surface point that faces the probe, with the tolerance opened to 89° so
  the fade beyond 30° shows. Per image column only the shallowest predicted surface counts; the
  beam does not reach surfaces behind the bone. Sample spacing 0.2 mm.
- Brightness: the brightest pixel within ±3 mm along the image column, minus the image median. The
  window absorbs the known 0.6–1.6 mm offset between echo and predicted surface.
- Grouping: points binned by the angle $\theta = \arccos c$ in 5° bins; median per bin, relative to
  the 0–5° bin. Femur 2634 points, tibia 3721 points.

| $\theta$ | Femur | Tibia |
|---|---|---|
| 0–15° | 0.88–1.00 (saturated) | 1.00 (saturated) |
| 15–20° | 0.40 | 0.60 |
| 20–25° | 0.07 | 0.26 |
| 25–30° | 0.00 | 0.09 |
| beyond 30° | 0.0–0.24 (few points, noisy) | ≤ 0.11 |

Figure: `figures/brightnessVsIncidence_m05.png`.

**Results.**

- Half-fade angle $\theta_{1/2} \approx 17°$ (femur) and $19°$ (tibia). Choosing $n$ so that the
  weight halves there, $n = \ln 0.5 / \ln\cos\theta_{1/2}$, gives $n \approx 16$ and $n \approx 12$.
  The earlier candidates 0, 2, 4 are far too gentle ($n = 4$ still gives 0.56 at 30°).
- The 20–30° band, about a quarter to a third of the points the 30° cut keeps, reads close to
  background even at the marker-based pose. This is the drag on the plain mean that incidence
  weighting is meant to remove.
- The fade is a cliff, not a slope: saturated up to about 15°, nearly gone by 25°. A power of $c$
  falls from 0° on, so with $n \approx 14$ it gives about 0.8 at 10° and 0.6 at 15°, where the echo
  is still fully bright. It still fits the data much better than $n = 4$.

**Caveats.** The display clips near 255, so the true fade inside 0–15° is hidden and the half-fade
angle is placed slightly late. Some femur readings beyond 30° come from other bright structures
inside the ±3 mm window. `tibia_shaft` has too few points near 0° for a per-group curve. One
session (m05), static pose mode.

## Planes with only grazing points (answer to O3b)

**Problem.** The weighted mean per plane divides by $\sum_m w_{im}$, which cancels the size of the
weights. A plane whose kept points all lie at 20–30° (weights about 0.13–0.4 for $n = 14$) still
gets full say in the mean over planes, although those angles read close to background even at the
marker pose. With the steep $n$ from the measurement above, this could matter.

**Options considered.**

1. Keep the weighted mean; every plane counts equally (kept).
2. Weight each plane by its mean weight $\bar w_i$ in a normalized mean over planes,
   $C = 1 - \sum_i \bar w_i E_i / \sum_i \bar w_i$. Rejected: the plane weights depend on the
   pose and are normalized, so the optimizer could lower the cost by turning the bone so that badly
   matching planes become grazing and drop out.
3. Divide by the number of points instead, $E_i = \frac{1}{M_i}\sum_m w_{im}\,\hat B_i(\mathbf{s}_{im})$,
   so a grazing-only plane has low evidence by itself. Rejected, see below.

**Check** (`checkGrazingOnlyPlanes.m` in this folder, 2026-12-04): all 25 m05 planes at the
marker-based pose, the real 30° cut, $n = 14$, and as a stand-in for $\hat B$ the brightest pixel
within ±3 mm along the column, rescaled from $b$ to $p$.

- Only 1 of 25 planes has no point under 15°: `femur_medial` #2, with 7 points (about 0.7 mm of
  line). All other planes have 31–95% of their points under 15°. The case option 1 handles badly
  hardly occurs.
- Rank correlation of the plane evidence with the plane's mean weight $\bar w_i$: 0.66 for the
  plain mean, 0.48 for option 1, 0.82 for option 3. Under option 3 a plane's evidence is decided
  mostly by how squarely the bone faces the probe, not by the image. With a steep $n$ that is a
  bias: $c^{14}$ changes from 0.62 at 15° to 0.81 at 10°, so the optimizer could lower the cost by
  turning the bone so that more points face the probe, wherever $\hat B$ is not zero, without
  lining up better with the echo. Option 1 cancels the overall size of the weights, so this pull
  does not exist.
- Incidence weighting raises the plane evidence at the marker pose in most planes (for example the
  `tibia_lateral` planes from about 0.54 to about 0.72), as intended.

**Decision.** Option 1. It leaves a rare, small problem in place and avoids a real bias. Caveats:
the echo stand-in is not $\hat B$, the marker pose is about 1 mm off the echo, one session only,
and the option 3 bias is reasoned from these numbers, not yet shown on a cost slice (stage 5 can
confirm it).

**Separate issue, not part of O3b.** A plane with a very short visible line (like `femur_medial` #2)
gets the same say as a plane with a 40 mm line. That was already so in `cost_intensityLine`, where
planes count equally on purpose. If it matters, a minimum line length per plane could be added
later.

## Steepness of the incidence weight (answer to O3c)

**Question.** Which values of $n$ to sweep, and is a power of $c$ the right shape? The measured fade
(section Brightness against incidence) is a cliff, while $c^n$ is a slope that already falls at 0°.

**Check** (`compareIncidenceWeightShapes.m` in this folder, 2026-12-04): cost slices on m05 around
the marker-based pose, both bones, all 6 optimizer axes over ±4 mm / ±4° (12 slices). The map is a
stand-in for $\hat B$: $R$ with an assumed $h = 1$ mm, then reach with $\sigma_r = 1.5$ mm and the
rescale; no $S$. Sampling as in the planned cost (0.1 mm, real 30° cut, weighted mean per plane).
Per shape: the dip (mean cost at the slice ends minus the lowest cost), where the lowest cost lies,
and the effective share of points that still count, $(\sum w)^2 / (M \sum w^2)$, per plane at the
marker pose.

| Shape | Dip relative to $n = 0$ | Effective points, median / worst plane |
|---|---|---|
| $n = 0$ | 1.00 | 100% / 100% |
| $n = 6$ | 1.09 | 98% / 93% |
| $n = 14$ | 1.18 | 93% / 75% |
| $n = 24$ | 1.27 | 87% / 57% |
| $n = 40$ | 1.37 | 74% / 43% |
| $n = 60$ | 1.46 | 60% / 33% |
| Smooth step, half at 18°, width 2° | 1.28 | 85% / 52% |

**Results.**

- The weight deepens the cost valley but does not move it: in every slice the lowest cost sits at
  the same offset for all shapes.
- There is no natural stopping point: the dip keeps growing up to $n = 60$. The price is fewer
  points that really count; beyond about $n = 24$ the worst plane leans on less than half of its
  line, which makes the term more sensitive to a few bright or dark pixels. The dip cannot show
  that cost; a sweep across seeds can.
- $n = 6$ adds only 9% over no weighting, so it is too close to "off" to be worth a sweep value.
- The smooth step behaves like $n = 24$ (1.28 against 1.27) but needs two settings, so it gives no
  reason to leave $c^n$. The down-weighting of the still-bright 10–15° points by $c^n$ does not show
  up as a problem here.

**Decision.** Keep $w = c^n$. Sweep $n \in \{0, 14, 24\}$: 0 is the "off" reference, 14 matches
the measured fade and keeps at least 75% of the points in every plane, 24 is the steep end before
planes start to rely on a few points (and equals the smooth step, so a win for 24 needs no step
trial). Default for demos and single runs: $n = 14$.

**Caveats.** The map is a stand-in (no $S$, $h$ assumed), the marker pose is about 1 mm off the echo,
one session only. A deeper dip means the term changes more during a run, which helps the balance
with P-IMLOP; it is not proof of better accuracy.

## Settings

| Setting | Proposed config name | Set per | Rule or default | Status |
|---|---|---|---|---|
| $b$ | – (computed) | image | median of the image | proposed |
| $p$ | `echoPeakPercentile` | image | 99.9th percentile of the image | proposed |
| $t$ | – (computed) | image | $b + (p - b)\,h/L$, see Tissue level | decided |
| $h$ → $\sigma_d$ | `boneEchoThicknessMm` | probe and scanner setting | 0.4 mm, measured on m05 with `measureBoneEchoThickness.m` (O5); 2.4 mm in the demos as an illustration | decided |
| $g$ | `belowGapMm` | dataset | just larger than bone band + trailing echoes ($\tau$); start at 3 mm (m05: trailing echoes under 24% of bone echoes) | proposed (hyperparameter) |
| $L$ | `belowWindowMm` | dataset | start at 6 mm (rounded; the earlier 6.4 mm came from the demo's 0.8 mm rows); must stop above the reverberation line (about one bone depth further down) | proposed (hyperparameter) |
| $L_{\min}$ | `belowWindowMinMm` | dataset | 3 mm | proposed |
| $n$ | `incidenceWeightExponent` | dataset | 0 = off (plain mean); sweep 0, 14, 24; default 14 (see Steepness of the incidence weight) | decided (hyperparameter) |
| $\sigma_r$ | `reachSigmaMm` | dataset | width of the reach blur; 0 = off (sharp $B$); sweep 1.5, 3, 5; starting value 1.5 mm (deepest valleys on m05, `demo3_reach.m`) | proposed (hyperparameter) |

Config names are proposals; follow the existing `fixedParameters` / `hyperparameters` split in
`config/optconfig_*.json`. Likely hyperparameters to sweep: `belowGapMm`, `belowWindowMm`, and the
reach width, and `incidenceWeightExponent` (including 0, which reproduces the unweighted cost for
comparison). `boneEchoThicknessMm` goes under `fixedParameters`, not `hyperparameters`.

## Decided

- Image intensity only. Never read `data.boneSurfaceMeasurements` or any segmentation output.
- Filters only, no per-image decisions: no thresholds that classify pixels, no line finding,
  no "deepest line" rule. Length/continuity and direction clues are left out: the long, smooth
  predicted line already rewards them.
- $R$ and $S$ as defined above, combined by multiplication; the window looks down the same
  column only.
- $R$ smooths along depth only, with a Gaussian rather than a box. Reasons: the cost changes
  smoothly as a predicted line moves (a box gives a flat bottom inside a thick band and kinks at
  its edges), its lowest point sits at the band centre, and `blurWithGaussian` already does it.
  Telling thick from thin works about equally well with both.
- $h$ (`boneEchoThicknessMm`) is a fixed parameter set from our own measurement of the images,
  not a swept hyperparameter. It describes the probe and scanner setting, not the optimization.
  Reasons not to sweep it now: judging a sweep needs accurate ground truth, which we don't have
  yet; seed scatter in the last sweep (about 0.7 mm) is likely larger than its effect; and its
  effect is tangled with the reach choice (O2). A small check sweep (0.5×, 1×, 2× the measured
  value) can follow once new ground truth exists.
- Echo thickness (O5, 2026-12-04): $h = 0.4$ mm for both bones, measured on m05 by script
  (`measureBoneEchoThickness.m`, section Echo thickness), not by hand. On m05 the bone echo is no
  thicker than other bright lines of the same brightness, so $R$ separates by brightness and $S$
  does most of the work of telling bone from layer lines.
- Uneven bone brightness (O3) is handled by incidence weighting of the sample points, not by
  changing $R$ or $S$. The incidence $c$ is taken from the existing facing score
  (`poseEvaluation.segmentFacingScore`), not from `PsiCT.faceNormals`, so the term does not depend
  on P-IMLOP. It is recomputed for every pose, at no extra geometry cost.
- Reach (O2): blur $B$ with a Gaussian of width $\sigma_r$ and rescale each map by its own maximum
  (section Reach). The distance-based score is dropped because finding "bone-like" pixels is
  recognition. $\sigma_r$ is a hyperparameter; its value is still to be chosen by sweep.
- Tissue level (O1): $t = b + (p - b)\,h/L$, so one full echo in the window gives $S = 0$
  (section Tissue level). It is computed per image from $b$ and $p$, adds no setting, and is not
  swept. $S$ detects "a real echo below"; telling thin tissue from thick bone stays with $R$.
- Weight versus facing tolerance (O3a, 2026-12-04): keep `normalFacingToleranceDeg` at 30° as a
  safety limit and let a steep incidence weight do the work. Reasons: on m05 the echo half-fades
  at about 17–19° (section Brightness against incidence), so a steep $n$ already gives the 20–30°
  band little weight (about 0.13 at 30° for $n = 14$), and loosening the cut would add little. The
  tolerance is also one shared setting in the `intersection` block of every config template, so
  changing it would change `intensityLine` and the other models too. Only $n$ is swept; the
  tolerance is not. The values of $n$ are decided under O3c.
- Planes with only grazing points (O3b, 2026-12-04): keep the weighted mean per plane, dividing by
  $\sum_m w_{im}$, with every plane counting equally (section Planes with only grazing points). On
  m05 only 1 of 25 planes is grazing-only, while dividing by the number of points would tie the
  evidence to geometry and let a steep weight pull the pose toward "facing the probe".
- Steepness of the incidence weight (O3c, 2026-12-04): keep the shape $w = c^n$ and sweep
  $n \in \{0, 14, 24\}$, default 14 (section Steepness of the incidence weight). On m05 cost slices
  a steeper weight deepens the valley without moving it, at the price of fewer points that count;
  a smooth step gives the same as $n = 24$ with two settings instead of one.
- Model name and use (O4, 2026-12-04): a stand-alone cost model named `intensityBoneLikelihood`
  (`cost_intensityBoneLikelihood.m`, `validate_cost_intensityBoneLikelihood.m`). The `intensity`
  prefix groups it with `intensityLine` and says that it reads only the image. It is a new model
  next to `intensityLine`, not a change to it, so the two can be compared on the same data. No
  combined model with P-IMLOP for now; if one is wanted later, it follows the `intensityPIMLOP`
  pattern ($C = w\,C_B + (1 - w)\,P$).
- Only linear probes for now: the beam runs along $+v$, so $\mathbf{e}_y$ is the beam direction
  everywhere. This assumption is shared with $S$ and with the existing facing filter.

Proposed defaults (recommended, not yet confirmed): the bottom-edge rule ($L_{\min}$, otherwise
$S = 1$), and measuring $b$ and $p$ automatically per image so that nothing is tuned by hand per
image ($t$ then follows from them).

## Open choices

- **O3 Uneven bone brightness** is decided in full (incidence weighting; O3a, O3b and O3c under
  Decided). The final value of $n$ comes from the sweep.
- **O5** is decided (see Decided). No open choices are left; the values of the hyperparameters
  ($\sigma_r$, $n$, $g$, $L$) come from sweeps.

## Where the code goes

The dev versions of the pieces below are in [`implementation/functions/`](implementation/README.md), under the
same names. This table lists where they go in the move phase.

| Piece | Location | Notes |
|---|---|---|
| Map computation | new function in `functions/bonePoseOptimization/inputPreparation/` (for example `computeBoneLikelihoodMaps.m`) | Takes `imagePlanesRef` and the settings only; returns $R$, $S$ and $\hat B$ for every plane, `[column, row]` layout like the images. Demos and checks call it directly to inspect $R$ and $S$ |
| Depth Gaussian for $\bar I$ | reuse `blurWithGaussian` (now a local function inside `smoothUltrasoundImages.m`) | Either let `smoothUltrasoundImages` accept separate sigmas per axis, or move `blurWithGaussian` to its own file so both callers share it |
| Call during preparation | `prepareBonePoseOptimizationInputs.m`, next to the `smoothUltrasoundImages` call | Store only $\hat B$, the map the cost reads, as `data.extra.intensityBoneLikelihood.maps`: one cell per plane, in `single` precision (the cost only interpolates it). $R$ and $S$ are not stored; demos and checks recompute them with the map function. That keeps the data at about 1.6 MB per image (24–40 MB for 15–25 images of 492×812 px) instead of about 9.6 MB per image for three maps in `double`. Build the maps only when the config uses this model, like `intensityLine.smoothedImages`. Preparation runs once per hyperparameter combination, so the maps can depend on hyperparameters |
| Evaluator | `functions/bonePoseOptimization/costModels/cost_intensityBoneLikelihood.m` | Reuse the sampling from `cost_intensityLine.m`; return the same top-level `details` fields |
| Incidence per sample point | inside the evaluator's sampling loop | `c = poseEvaluation(i).segmentFacingScore(poseEvaluation(i).probeFacingSegmentMask)`; repeat `c(k)` for every sample point placed on segment `k`. No change to `functions/2D3Dintersection/` |
| Validator | `costModels/validate_cost_intensityBoneLikelihood.m` | Added together with the evaluator |
| Registration | `costModels/getBonePoseCostDefinition.m` | One new `case 'intensityBoneLikelihood'` |
| Config templates | `config/optconfig_oneSweep_intensityBoneLikelihood.json`, `config/optconfig_hyperparamSweep_intensityBoneLikelihood.json` | Scripts read the `.local.json` copies |
| Tests | `functions/bonePoseOptimization/tests/testBonePoseCostIntensityBoneLikelihood.m` | Function-based, like `testBonePoseCostDispatcher.m` |

## Test plan

Synthetic images with known answers, so the tests need no ground truth:

1. **Single column, exact values.** Background 16 with one bright band: check $R$, $\mu$, $S$, $B$ by hand.
   A thin line ($\tau \ll \sigma_d$) peaks at $R \approx \tau/h$; a band with $T \ge 2h$ peaks at $R \approx 1$.
   Smoothing is along depth only: an image that varies only sideways is unchanged by $\bar I$.
2. **Layer vs bone.** Bright line with a bone-like echo below versus bright band with background below: $B$ of the bone is clearly higher.
   A thin line with only faint speckle below is separated mainly by $R$ (thin), not by $S$.
3. **Trailing echoes.** Faint echoes 2–4 mm under the bone: small $g$ lowers the bone's $S$; $g \ge \tau$ restores it.
4. **Bottom edge.** Pixel whose window is shorter than $L_{\min}$ gets $S = 1$; partial window uses only rows inside the image.
5. **Shapes and ranges.** $R$, $S$, $B$ have the image size and lie in [0, 1].
6. **Independence from segmentation.** The map function's inputs contain no segmentation fields; the cost runs on `data` without `boneSurfaceMeasurements`.
7. **Cost direction.** On a synthetic plane, a pose whose predicted line lies on the band gives a lower cost than a pose 2 mm off.
8. **Incidence weight, n = 0.** With `incidenceWeightExponent = 0` the cost equals the plain-mean cost exactly.
9. **Incidence weight, uneven echo.** Synthetic curved bone whose echo brightness falls as $c^m$:
   at the correct pose the weighted cost is lower than the plain cost, and the cost dip (cost far
   off minus cost at the correct pose) is deeper.
10. **Incidence alignment.** On a small mesh, the weight attached to each sample point equals the
    facing score of the segment it was placed on.
11. **Tissue level.** A window holding exactly one echo of thickness $h$ at level $p$ on background
    $b$ gives $\mu = t$ and so $S = 0$; a window of pure background gives $S = 1$.

Then, on real data: compute $R$, $S$, $B$ for the femur and tibia images and check by eye that the
bone stays bright and the layer lines fade.

## Evidence so far

- Sweep `intensityPIMLOP_20261106_144439_500`: median change during a run 0.0017 for the intensity
  term versus 0.35 for P-IMLOP; equal contribution only at weight ≈ 0.992.
- Tibia images (`validSnapshots_20260910_172849.mat`): blurred echo peak ÷ 255 is 0.24 / 0.16 / 0.12 at
  σ = 1.5 / 3 / 5 mm, background 0.06. Level 3–10 mm below the echo ≈ 16 (background) in most
  images; above 16–31. Lateral images #1–3 show texture on both sides.
- Phantom femur (frontal): thin layer lines as bright as the bone above it, trailing echoes under the bone.
- m05 brightness against incidence: echo saturated up to about 15°, half at about 17° (femur) / 19°
  (tibia), nearly gone by 25° (see Brightness against incidence).
- m05 planes at the marker pose: 1 of 25 has no point under 15° (7 points); plane evidence follows
  the mean weight with rank correlation 0.48 for the weighted mean and 0.82 when dividing by the
  number of points (see Planes with only grazing points).
- m05 cost slices with a stand-in map: the incidence weight deepens the valley by 18% at $n = 14$
  and 27% at $n = 24$ without moving it; effective points in the worst plane 75% and 57% (see
  Steepness of the incidence weight).
- Bone echo thickness along depth: under 1 mm in the September tibia depth profiles (Figure 6,
  Appendix A of the HTML). Measured on m05: 0.43 mm at half height (femur 0.40, tibia 0.45), no thicker than
  other bright lines of the same brightness; $S$ with $h = 0.4$ mm and $g = 3$ mm gives bone a median
  of 0.99 and other bright lines 0.00 (see Echo thickness).

**Dev implementation on m05 tibia** (2026-12-04). Setup: 15 images from `data/processed` and no
segmentation input. The coarse start is 10.0 mm / 9.5° from the marker pose. Slices run ±10 mm / ±10°
around the marker pose. Details are in [`implementation/README.md`](implementation/README.md).

- **Maps.** $b = 0$ in every image (black background) and $p$ = 232–254. 69–98% of the bright pixels
  ($R > 0.5$) keep $B > 0.5$; $S$ mainly removes the upper lines of stacked echoes in the shaft
  images. With $g = 1$ mm the bone itself fades because of trailing echoes, so 3 mm stands. Deep
  reverberation lines keep a high $B$; only the pose can reject them.
- **Baseline `intensityLine`** (σ = 1.5 / 3 / 5 mm): the blurred bone peak is 0.28 / 0.17 / 0.09 of
  255. Start minus marker cost is 0.009 / −0.002 / −0.003, so at 3 and 5 mm the start scores better
  than the marker pose.
- **Reach (plain mean, $n = 0$):** start minus marker is 0.076 / 0.066 / 0.008 / −0.023 for
  $\sigma_r$ = 0 / 1.5 / 3 / 5 mm. 1.5 mm gives the deepest valleys and is the starting value. At the
  same 1.3 s per call, the new cost separates start and marker 7× more than `intensityLine` at
  σ = 1.5 mm.
- **Incidence weighting** ($\sigma_r = 1.5$ mm): start minus marker is 0.066 / 0.164 / 0.214 for
  $n$ = 0 / 14 / 24. The lowest point on the straight path from the marker pose to the start moves
  from 60% to 15% of the way, and turn about x gets a clear valley.
- **Where the minimum lies.** With every setting, and with `intensityLine` too, the slices are lowest
  about 2–3 mm off in shift x and 1 mm in shift z. The 1 mm fits the known depth offset of the m05
  marker pose. The x offset and the weak valley in turn about x without weighting suggest that the
  images constrain these directions least, and the start error lies mostly along them.
- **CMA-ES from the coarse start** (Stage 5, `demo5_runFromCoarseStart.m`): population 12, 600
  evaluations, 2 seeds per combination. The start is 10.6 mm (surface RMS) from the marker pose.
  - Without weighting, the new cost and `intensityLine` both end 6–9 mm away.
  - $n = 24$ with $\sigma_r$ = 3 or 5 mm is the only setting where both seeds agree: 4.0–4.8 mm,
    with the bone origin 1.0–1.4 mm and 2.5–3.1° off.
  - In 19 of 20 runs the best cost is lower than the cost at the marker pose. The remaining
    distance therefore lies in the cost (or in the marker pose), not in the search.

## References

Literature behind the clues and the "read a bone-enhanced image under the predicted surface"
approach: see section 11 of `boneLikelihoodMap.html` (Jain 2004; Foroughi 2007; Jia 2016;
Pandey 2018; Brendel 2002/2003; Tümer 2018; Penney 2006; Karamalis 2012; Hacihaliloglu 2009/2011).

Related code: `functions/bonePoseOptimization/costModels/cost_intensityLine.m`,
`functions/bonePoseOptimization/inputPreparation/smoothUltrasoundImages.m`,
`functions/bonePoseOptimization/inputPreparation/prepareBonePoseOptimizationInputs.m`,
`functions/bonePoseOptimization/poseEvaluation/computeProbeFacingPixelsForPose.m`,
`functions/2D3Dintersection/selectProbeFacingIntersectionSegments.m`.

## Design history

Short record of how the design got here, so later readers see the reasoning, not only the result.

- **2026-11-11.** The literature report listed "reflection at bone thickness" (smoothing at the
  bone echo thickness, so thin layer lines respond less) as a separate approach "B", next to the
  bone-likelihood map "A".
- **2026-11-13.** "B" turned out to be the reflection score `R` inside `B = R .* S`, not a separate
  term. It also turned out to be the current `cost_intensityLine` smoothing with different settings
  (see Relation to the current intensity term). It is therefore documented here and gets no folder
  of its own.
- **2026-11-13.** Box versus Gaussian compared with an interactive demo (section 5.1, "Box or Gaussian", of the HTML):
  Gaussian chosen. The echo thickness $h$ made a fixed, measured parameter rather than a
  hyperparameter.
- **2026-11-13.** The literature report's approach "C" (weight sample points by how squarely the
  beam hits the surface) checked against A and B: no overlap. A and B change the per-pixel map that
  is read; C changes how much each sample point counts. It is the proposed answer to O3, so it is
  documented here, not in a folder of its own. Concerns raised and settled: (1) the normals come
  from the intensity cost's own geometry step, not from P-IMLOP's `PsiCT.faceNormals`; (2) the
  incidence is already computed for every pose by the facing filter, so weighting adds no geometry
  work; (3) a convex probe would need a beam direction per point (from a virtual apex), but also a
  new pixel-to-mm mapping across the codebase, so only linear probes are assumed for now.
- **Side note (not part of this term).** `computeOutwardFaceNormals` recomputes the face normals
  for every plane and every pose, although they never change in the CT frame. Computing them once
  during preparation and rotating them per pose would speed up the current intensity cost too.
- **2026-11-13.** `boneLikelihoodMap.html` restructured as a method proposal: problem,
  requirements, three observations (bright and thick, nothing below, dim where tilted), each
  leading to one part of the method (per-image map `R`, `S`, reach; per-pose incidence weight),
  then the final cost, a validation plan (ground-truth-free checks first) and the open points.
  Incidence weighting is now part of the method from the start, not an add-on section.
- **2026-11-30.** O2 decided: blur and rescale. The distance-based score was dropped because it
  needs to know which pixels are bone-like, which is recognition, and the term must not depend on
  segmentation in any form.
- **2026-12-04.** O1 decided: $t = b + (p - b)\,h/L$. Starting point: tissue can be as bright as
  bone, but bone is usually thicker. So thickness stays with $R$, and $S$ only detects a real echo
  below, which gives a level with a physical meaning and no new setting. The percentile candidate
  was dropped. The HTML demo of section 5.2 now uses this rule ($t \approx 98$ instead of a fixed 45),
  so its layer line is told apart mainly by $R$.
- **2026-12-04.** Brightness against incidence measured on m05 (`measureBrightnessVsIncidence.m`),
  prompted by the observation that the bright line seems to appear only well within 30°. It
  confirmed that: half-fade at about 17° (femur) and 19° (tibia). Proposed for O3a: keep the 30°
  cut, use a steep weight. Proposed for O3c: candidates $n \in \{0, 6, 14\}$ instead of
  $\{0, 2, 4\}$. Not decided yet.
- **2026-12-04.** O3a decided: keep the 30° facing cut as a safety limit and let a steep weight do
  the work; only $n$ is swept. O3c (the values of $n$) stays open.
- **2026-12-04.** O3b decided: keep the weighted mean per plane. Dividing by the number of points
  was first suggested, because it lets grazing-only planes fade by themselves without a plane
  weight that could be gamed. The m05 check (`checkGrazingOnlyPlanes.m`) turned that around: such
  planes are rare (1 of 25, 7 points), and dividing by the number of points ties the evidence to
  geometry (rank correlation 0.82 with the mean weight), which a steep weight would turn into a pull
  toward "facing the probe".
- **2026-12-04.** O3c decided: keep $w = c^n$, sweep $n \in \{0, 14, 24\}$, default 14. The earlier
  proposal $\{0, 6, 14\}$ was changed by the m05 cost-slice check (`compareIncidenceWeightShapes.m`):
  $n = 6$ is barely different from off (+9% dip), steeper keeps deepening the valley without moving
  it, and the useful limit is set by how many points still count, not by the fit to the fade curve.
  A smooth step in angle was tried and behaved like $n = 24$, so the one-setting power stays.
- **2026-12-04.** O4 decided: a stand-alone cost model named `intensityBoneLikelihood`, with no
  combined P-IMLOP model for now. Options considered: `boneLikelihood` (matched the folder and doc
  names), `intensityBoneLikelihood`, `boneEcho`, `intensityLikelihood`. The `intensity` prefix was
  chosen so the model groups with `intensityLine` and says that it reads only the image. The design
  folder and documents keep the name "bone-likelihood map", which names the map, not the model.
- **2026-12-04.** O5 decided: $h = 0.4$ mm, measured on m05 by script (`measureBoneEchoThickness.m`)
  instead of by hand; median 0.43 mm, rounded. Earlier guesses (1 mm in the checks, 2.4 mm in the
  demos) were 2–6 times too large. The measurement also corrected the premise of O1: the bone echo
  is no thicker than other bright lines of the same brightness, it only saturates more. The O1 rule
  still works ($S$ separates bone from other lines clearly at $h/L = 0.0625$), so it stays, and its
  guessed 0.1–0.4 sanity range is dropped. $g = 3$ mm is proposed as the starting gap. The O3c check
  used a stand-in map with $h = 1$ mm ($\sigma_d = 0.4$ mm instead of 0.16 mm); its conclusions should
  barely change, because the 1.5 mm reach blur dominates both. The O3b check did not use $h$.
- **2026-12-04.** Map storage decided: `data.extra.intensityBoneLikelihood.maps` holds only $\hat B$,
  one `single` map per plane. A first version stored $R$, $S$ and $\hat B$ in `double` for
  inspection, but that is about 145–240 MB for 15–25 images, copied wherever `data` goes (for
  example to parallel workers). Demos and checks recompute $R$ and $S$ with the map function
  instead; the stored data drops to about 24–40 MB.
- **2026-12-04.** Window length $L$ rounded from 6.4 mm to 6 mm. The 6.4 mm came only from the demo's
  8 rows of 0.8 mm, so it was an arbitrary value; $L$ stays a hyperparameter (like $g$ and
  $\sigma_r$), and 6 mm is the start of its sweep. The tissue-level fraction becomes
  $h/L \approx 0.067$. The m05 $S$ check was rerun with 6 mm: medians unchanged (bone 0.99, other
  lines 0.00 at $g = 3$ mm). The HTML demos keep 6.4 mm, which fits their 0.8 mm rows.
- **2026-12-04.** `boneLikelihoodMap.html` reorganized: the method sections (5–7) explain the
  concepts and state the chosen values, all m05 checks are collected in section 8 ("Evidence from
  our data"), and the O1–O5 decisions are listed in one table in Appendix B.
- **2026-12-04.** Dev implementation, Stages 0–4, in `implementation/` (on branch
  `feature/intensityBoneLikelihood`). Everything is developed in `devs/`, including helper
  functions: a copy of the Gaussian blur, the slice and path evaluators, and the preparation step
  `addBoneLikelihoodMapsToData`. Code moves to `functions/` and `examples/` in a later phase. $S$
  is always on (no switch), so it comes before the cost model. The dev cost is called directly,
  because registration lives in `functions/`. Framework sweeps move to the move phase. Starting
  value $\sigma_r = 1.5$ mm, chosen from the m05 slices (see Evidence so far).
