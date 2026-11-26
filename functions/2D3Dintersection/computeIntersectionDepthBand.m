function band = computeIntersectionDepthBand(meshCT, T_CT_ref, poseCovariance, pivotPointRef, plane, confidence, normalFacingToleranceDeg)
%COMPUTEINTERSECTIONDEPTHBAND Turn bone-pose uncertainty into a depth band in one image.
%   BAND = COMPUTEINTERSECTIONDEPTHBAND(MESHCT, T_CT_REF, POSECOVARIANCE,
%   PIVOTPOINTREF, PLANE, CONFIDENCE, NORMALFACINGTOLERANCEDEG) returns, for
%   each image column, the depth of the predicted probe-facing bone surface
%   and a band around it that covers the bone-pose uncertainty with the
%   requested confidence.
%
%   The bone pose behind the intersection line is not exact, so a single
%   line hides how far the prediction could move and a millimetre gap to the
%   bright echo cannot be judged. The band makes that visible: the echo
%   lying inside it means the gap is explained by the pose uncertainty.
%
%   The calculation uses sigma points with linear propagation:
%   1. POSECOVARIANCE is split into six independent wiggle directions, each
%      with its own standard deviation (an eigen-decomposition).
%   2. The pose is pushed +1 and -1 standard deviation along each direction,
%      and the mesh is intersected with the image for each pushed pose. That
%      gives 12 extra lines next to the nominal one.
%   3. In every column, half the difference between the +1 and -1 lines is
%      how much that wiggle moves the line. The six wiggles are independent,
%      so their effects add as a root-sum-square, just as independent errors
%      do. Multiplying by the normal quantile of CONFIDENCE (1.96 for 0.95)
%      gives the half band width.
%   The per-column combination matters. Taking the shallowest and deepest of
%   the 12 lines would make the band too narrow, because a tilt makes the
%   line deeper on one side and shallower on the other, and in reality
%   several wiggles happen at the same time.
%
%   The depth in a column is the shallowest probe-facing crossing, the first
%   bone surface the beam meets. A column is left out of the band when the
%   nominal line or any pushed line has no probe-facing crossing there, for
%   example near the image edge, so the band is never guessed.
%
%   Inputs:
%       meshCT                   - triangulation of the bone in CT (mm).
%       T_CT_ref                 - 4x4 CT to ref transform of the nominal pose.
%       poseCovariance           - 6x6 covariance of the six-value wiggle
%                                  [vx; vy; vz; wx; wy; wz] used by
%                                  stateVectorToTMatrix (mm and rad, ref axes).
%       pivotPointRef            - 3x1 pivot of those six values (mm, ref).
%       plane                    - Image-plane struct with p0, ex, ey, n, W, H,
%                                  nRows and nCols, as built by the ultrasound
%                                  pipeline (all in ref).
%       confidence               - Two-sided confidence level, 0 < value < 1.
%       normalFacingToleranceDeg - Probe-facing tolerance (deg), the same value
%                                  the pipeline uses for the nominal line.
%
%   Output:
%       band - Struct with fields:
%                columns       - 1xK image columns where the band is defined;
%                depthRow      - 1xK nominal line depth (image rows);
%                upperRow      - 1xK shallow band edge (image rows);
%                lowerRow      - 1xK deep band edge (image rows);
%                halfWidthMm   - 1xK half band width (mm);
%                medianWidthMm - median full band width (mm), NaN if invalid;
%                confidence    - the confidence level used;
%                isValid       - true when at least one column has a band;
%                status        - "Valid" or the reason it is not.

% Depths are computed in mm along the image rows and only converted to
% pixels at the end, using the same pixel size the browser uses to draw the
% line (column = u / du + 1, row = v / dv + 1), so band and line coincide.
du = plane.W / plane.nCols;
dv = plane.H / plane.nRows;

% The result starts as an empty, invalid band, so every early exit below
% returns a complete struct that only needs its status filled in.
band = struct( ...
    'columns', zeros(1, 0), ...
    'depthRow', zeros(1, 0), ...
    'upperRow', zeros(1, 0), ...
    'lowerRow', zeros(1, 0), ...
    'halfWidthMm', zeros(1, 0), ...
    'medianWidthMm', NaN, ...
    'confidence', confidence, ...
    'isValid', false, ...
    'status', "");

% A pushed pose can miss a part of the image that the nominal pose reaches,
% and the mesh helpers would then warn many times per image. Those cases
% already show up as gaps in the band, so the warnings are muted here and
% restored automatically when the function returns.
warningState = warning('off', 'all');
restoreWarnings = onCleanup(@() warning(warningState)); %#ok<NASGU> % restores on exit

%% 1. Split the covariance into six independent wiggles
% The covariance usually couples its six values (a shift often comes with a
% tilt). Its eigenvectors are the directions in which the wiggles are
% independent, and each eigenvalue is the variance along its direction, so
% its square root is that wiggle's standard deviation. The matrix is
% symmetrised first, and tiny negative eigenvalues from round-off are
% treated as zero.
[directions, variances] = eig((poseCovariance + poseCovariance.') / 2, 'vector');
standardDeviations = sqrt(max(variances, 0));

%% 2a. Depth of the line for the nominal pose
% The nominal line is the one the browser already draws. Without it there is
% nothing to put a band around, so an image without a probe-facing crossing
% ends here with a reason.
nominalDepthMm = probeFacingDepthPerColumn(meshCT, T_CT_ref, plane, du, dv, normalFacingToleranceDeg);
if all(isnan(nominalDepthMm))
    band.status = "Invalid: no probe-facing intersection for the nominal pose.";
    return
end

%% 2b. Depth of the line for each wiggle pushed both ways
% Each independent wiggle is applied as one standard deviation in both
% directions about the pivot, with the same function the optimiser uses to
% move a bone, and the line is recomputed for both pushed poses. Half their
% difference is how far that wiggle of 1 sd moves the line in each column.
% Using +1 and -1, instead of +1 and the nominal line, cancels most of the
% curvature of the real response and keeps the estimate centred.
% A wiggle with zero size cannot move the line and is skipped.
depthChangeMm = zeros(numel(standardDeviations), plane.nCols);
for directionIndex = 1:numel(standardDeviations)
    if standardDeviations(directionIndex) == 0
        continue
    end
    wiggle = standardDeviations(directionIndex) * directions(:, directionIndex);
    T_plus  = stateVectorToTMatrix( wiggle, T_CT_ref, pivotPointRef);
    T_minus = stateVectorToTMatrix(-wiggle, T_CT_ref, pivotPointRef);
    depthPlusMm  = probeFacingDepthPerColumn(meshCT, T_plus,  plane, du, dv, normalFacingToleranceDeg);
    depthMinusMm = probeFacingDepthPerColumn(meshCT, T_minus, plane, du, dv, normalFacingToleranceDeg);
    depthChangeMm(directionIndex, :) = (depthPlusMm - depthMinusMm) / 2;
end

%% 3a. Combine the six wiggles per column
% The six wiggles are independent, so the standard deviation of the line
% depth in a column is the root-sum-square of their six depth changes.
% Scaling by the normal quantile of the confidence level, sqrt(2) *
% erfinv(confidence), turns that into the half width of the band (1.96 sd
% for 0.95). A column where any line was missing carries a NaN through the
% sum and is dropped together with columns where the nominal line is absent.
halfWidthAllMm = sqrt(2) * erfinv(confidence) * sqrt(sum(depthChangeMm .^ 2, 1));
columns = find(isfinite(nominalDepthMm) & isfinite(halfWidthAllMm));
if isempty(columns)
    band.status = "Invalid: the pushed poses leave no column with a complete band.";
    return
end

%% 3b. Express the band in image rows for drawing
% The band is stored around the nominal line, in the browser's row units, so
% it can be drawn on the image directly. The median full width summarises
% how thick the band is for this image in one number.
depthMm     = nominalDepthMm(columns);
halfWidthMm = halfWidthAllMm(columns);
band.columns       = columns;
band.depthRow      = depthMm / dv + 1;
band.upperRow      = (depthMm - halfWidthMm) / dv + 1;
band.lowerRow      = (depthMm + halfWidthMm) / dv + 1;
band.halfWidthMm   = halfWidthMm;
band.medianWidthMm = median(2 * halfWidthMm);
band.isValid       = true;
band.status        = "Valid";
end


function depthMm = probeFacingDepthPerColumn(meshCT, T_CT_ref, plane, du, dv, normalFacingToleranceDeg)
%PROBEFACINGDEPTHPERCOLUMN Shallowest probe-facing crossing in each image column.
% Returns a 1 x nCols depth (mm along the image rows' direction), NaN in
% columns without a probe-facing crossing. The line is found with the same
% helpers the pipeline uses, so the nominal depth matches the drawn line.

% Columns stay NaN unless a probe-facing segment reaches them.
depthMm = nan(1, plane.nCols);

% The intersection helper loops over the triangles one by one, and it runs
% 13 times per image here. Only triangles that cross the image's plane can
% produce a segment, so the mesh is moved into ref and all other triangles
% are dropped first. The full vertex list is kept, because the probe-facing
% test uses the centroid of all vertices to tell outside from inside.
pointsRef = applyRigidTransform(meshCT.Points, T_CT_ref);
signedDistance = (pointsRef - plane.p0(:).') * plane.n(:);
faces = meshCT.ConnectivityList;
crossesPlane = min(signedDistance(faces), [], 2) <= 0 & max(signedDistance(faces), [], 2) >= 0;
mesh = struct('V', pointsRef, 'F', faces(crossesPlane, :));
if isempty(mesh.F)
    return
end

% With the relevant triangles selected, the plane cuts them into segments
% in image coordinates. Only the segments whose surface faces the probe are
% kept, because those form the bright echo the band is compared with.
[~, ~, segments3D, segmentsUV, segmentFaceIdx] = meshPlaneIntersectionPixels(mesh, plane);
if isempty(segments3D)
    return
end
[~, ~, facingSegmentsUV] = selectProbeFacingIntersectionSegments( ...
    mesh, segments3D, segmentsUV, segmentFaceIdx, plane, du, dv, ...
    plane.nRows, plane.nCols, normalFacingToleranceDeg);

% Each probe-facing segment is sampled at the centres of the columns it
% spans, u = (column - 1) * du, by straight-line interpolation of its depth.
% Where two surfaces lie under one column, the shallower one wins, because
% the beam meets it first. A vertical segment has no single depth within its
% column and is skipped.
for segmentIndex = 1:numel(facingSegmentsUV)
    segment = facingSegmentsUV{segmentIndex};
    uStart = segment(1, 1); uEnd = segment(2, 1);
    if abs(uEnd - uStart) < eps(max(plane.W, 1))
        continue
    end
    firstColumn = ceil(min(uStart, uEnd) / du) + 1;
    lastColumn  = floor(max(uStart, uEnd) / du) + 1;
    columns = max(firstColumn, 1):min(lastColumn, plane.nCols);
    if isempty(columns)
        continue
    end
    u = (columns - 1) * du;
    v = segment(1, 2) + (u - uStart) / (uEnd - uStart) * (segment(2, 2) - segment(1, 2));
    depthMm(columns) = min(depthMm(columns), v, 'omitnan');
end
end
