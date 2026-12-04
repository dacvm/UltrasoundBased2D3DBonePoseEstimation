# intensityBoneLikelihood: development implementation

Dev version of the cost model designed in [`../notes.md`](../notes.md). It's built in stages, each with
a demo that shows what the stage adds. Everything stays in this folder, including the helper
functions. Nothing in `functions/`, `examples/` or `config/` changes. The code moves there in a
later phase, once the dev version is accepted (see [Move phase](#move-phase)).

## How to run

1. Run `makeIntensityBoneLikelihoodDevSetup.m` once. It prepares the m05 tibia exactly as an
   optimization run does, with no segmentation input, and saves
   `output/devs/intensityBoneLikelihood/devSetup_T.mat`. This file is git-ignored.
2. Run the demos in stage order. Each one resolves its paths from its own location, so it runs from
   any folder.
3. Run the tests from the project root:
   ```
   matlab -batch "assertSuccess(runtests('devs/newIntensityCostFunction/boneLikelihoodIntensity/implementation/tests'))"
   ```
   The tests use synthetic data only.

The slice demos score every pose with `parfor`. They run fastest with the Parallel Computing
Toolbox, which starts a pool on first use.

## Layout

| Path | Contents |
|---|---|
| `./` | This README, the setup maker and the `demo*` scripts |
| `functions/` | Dev functions: the map function, the cost and its validator, and the helpers |
| `tests/` | Function-based tests on synthetic data |

## Stages

Each stage ends with a dev function, a synthetic test, a demo and a row here. The demos call the dev
functions and never copy their code. Setting $\sigma_r = 0$ or $n = 0$ gives exactly the previous
stage's result.

| Stage | Adds | Dev code | Demo | What the demo shows | Status |
|---|---|---|---|---|---|
| 0 Foundations | Setup and shared tools | `makeIntensityBoneLikelihoodDevSetup.m`, `sampleProbeFacingSegments.m`, `recentreDataOnPose.m`, `computeCostSlices.m`, `plotCostSlices.m` | `demo0_predictedBoneLine.m` | The cut, the probe-facing line, its sample points and their tilt, on one image at the marker pose | Done |
| | | | `demo0_currentIntensityLine.m` | Baseline `intensityLine` on m05: the blurred bone peak reaches only 0.28 / 0.17 / 0.09 of 255 at σ = 1.5 / 3 / 5 mm. The valleys are shallow and partly off centre. At σ = 3 and 5 mm the start pose scores *better* than the marker pose | Done |
| 1 Reflection score $R$ | $b$, $p$, depth Gaussian with $h = 0.4$ mm, rescale | `blurImageWithGaussian.m`, `computeBoneLikelihoodMaps.m` returning $R$ | `demo1_reflectionScore.m` | One column, then one image, then all images. On m05, $b = 0$ in every image (black background) and $p$ = 232–254. $R$ is close to the rescaled brightness, so trailing echoes under the bone also score high (about 0.3) | Done |
| 2 Nothing-below score $S$ | $S$ with $g = 3$, $L = 6$, $L_{\min} = 3$ mm and the $t$ rule; $B = R \cdot S$ | Map function extended | `demo2_nothingBelowScore.m` | One column with the window, then $R$, $S$ and $B$ on one image, $g$ = 1 against 3 mm, and $B$ of all images. On m05 the tissue above the bone is mostly dark, so $S$ mainly removes the upper lines of stacked echoes: 69–98% of bright pixels ($R > 0.5$) keep $B > 0.5$, lowest in the shaft images. With $g = 1$ mm the trailing echoes fall into the bone's window and the bone fades. Deep reverberation lines (35–45 mm) keep a high $B$; only the pose can reject them | Done |
| 3 Reach and the cost | $\hat B$ with $\sigma_r$ (0 = off); the cost called directly | Map function extended; `addBoneLikelihoodMapsToData.m` (the preparation step); `cost_intensityBoneLikelihood.m`, `validate_cost_intensityBoneLikelihood.m`; `evaluateCostAtPoses.m` | `demo3_reach.m` | $\hat B$ for $\sigma_r \in \{0, 1.5, 3, 5\}$ mm, slices ±10 mm / ±10° around the marker pose, and the cost along the straight path to the coarse start. $\sigma_r = 1.5$ mm gives the deepest valleys, and the start scores 0.066 worse than the marker pose (3 mm: 0.008; 5 mm: −0.023, like `intensityLine`), so 1.5 mm is the starting value. For every width the path is lowest 40–70% of the way to the start. The slices are lowest about 2–3 mm off in shift x and 1 mm in shift z, and are flat in turn about x: the start error lies mostly along directions the images constrain weakly | Done |
| | | | `demo3_costFunctionCall.m` | The cost called as the optimizer calls it, with the config built through the validator, and per-plane evidence at the start and marker poses next to `intensityLine` (σ = 1.5 mm). The start-minus-marker difference is 0.066 against 0.009 (7× larger), at the same 1.3 s per call (geometry dominates). 11 of 15 planes prefer the marker pose; planes 5, 6, 7 and 14 prefer the start | Done |
| 4 Incidence weighting | $w = c^n$, weighted mean per plane; $n$ added to the validator | Cost extended (also returns the incidence and map value of every sample point) | `demo4_incidenceWeighting.m` | The weights along one line, the value read against tilt over all images, and slices for $n = 0, 14, 24$ ($\sigma_r = 1.5$ mm). Weighting more than doubles the start-minus-marker difference (0.066 / 0.164 / 0.214). It moves the lowest point of the path from 60% to 15% of the way, about 1.5 mm from the marker pose, and gives turn about x a clear valley. In the worst plane, 75% ($n = 14$) and 57% ($n = 24$) of the points still count | Done |

Stage 5, optimizer runs from the coarse start (`cmaes_parfor` called directly with the dev cost), is
optional and not started.

## Data used

- **m05 tibia:** 15 images (`tibia_lateral`, `tibia_medial` and `tibia_shaft`, 5 each), from the
  `data/processed` inputs of `config/optconfig_oneSweep_intensityLine.json`.
- **Coarse start pose:** 10.0 mm and 9.5° from the marker pose.
- **Femur:** not prepared, because it has no coarse registration yet.

## Move phase

Once the dev version is accepted:

1. Move the functions into `functions/bonePoseOptimization/`: the map function and the blur go to
   `inputPreparation/` (the blur replaces the local `blurWithGaussian`), and the cost and validator
   go to `costModels/`.
2. Register the model in `getBonePoseCostDefinition.m`.
3. Build the maps in `prepareBonePoseOptimizationInputs.m`.
4. Add the two config templates.
5. Move the demos to `examples/intensityBoneLikelihood/`.
6. Let `example_costFunctionInAction.m` use `computeCostSlices`.
7. Run the framework sweeps.
