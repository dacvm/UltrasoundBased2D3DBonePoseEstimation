function uncertainty = estimatePinPoseUncertainty(pin, T_pin_ref_rows, markerFitResidualsRows, T_pin_ref)
%ESTIMATEPINPOSEUNCERTAINTY Estimate how much a marker-based bone pose could wiggle.
%   UNCERTAINTY = ESTIMATEPINPOSEUNCERTAINTY(PIN, T_PIN_REF_ROWS,
%   MARKERFITRESIDUALSROWS, T_PIN_REF) returns a 6x6 covariance that says
%   how far the bone pose T_PIN_REF could plausibly be off, because it was
%   derived from four noisy pin markers.
%
%   Every bone pose in the ultrasound pipeline is fitted from only four pin
%   markers, so a small marker error tilts the whole bone about the pin. At
%   the imaging sites, 150-200 mm away, that tilt moves the bone surface by
%   millimetres. This function puts a number on it: the plausible size of
%   each of the six ways the pose can "wiggle" (three shifts and three
%   rotations). computeIntersectionDepthBand later turns this covariance
%   into a band around the intersection line in each image.
%
%   The same rule holds for every pose, whether it comes from one CSV row
%   or is the average of many:
%     covariance = fitCovariance + spreadCovariance
%   - fitCovariance says how loosely four markers pin the pose down, given
%     the marker noise sigma. sigma comes from the marker-fit residuals of
%     all rows behind the pose, pooled. It is deliberately not divided by the
%     number of rows: most of the residual is a CT-to-marker mismatch that
%     repeats in every row, so averaging rows does not remove it.
%   - spreadCovariance says how much the per-row poses scatter around
%     T_PIN_REF. With one row, that row is T_PIN_REF itself, so the term is
%     zero and no special case is needed.
%
%   A wiggle is written as six values [vx; vy; vz; wx; wy; wz] along the ref
%   axes, the same convention as stateVectorToTMatrix: v shifts a pivot
%   point by v mm, and w turns the bone about that pivot (rotation vector in
%   radians). The pivot is the centre of the four markers at T_PIN_REF.
%   Turning about the marker centre keeps the shift values and the rotation
%   values independent of each other, so each number can be read on its own.
%   The covariance only has a meaning together with this pivot, which is
%   therefore returned as well.
%
%   Inputs:
%       pin                    - One entry of the CT model's bonepins struct,
%                                with fields marker_centroids (3x4 marker
%                                centres in CT, mm) and T_pin_CT (4x4 pin
%                                frame to CT transform).
%       T_pin_ref_rows         - 4x4xN pin poses in ref, one per CSV row that
%                                is behind the pose (N >= 1).
%       markerFitResidualsRows - 4xN marker-fit distances (mm) of the same
%                                rows, as returned by estimatePinPoseFromMarkers
%                                in markerFitResiduals.
%       T_pin_ref              - 4x4 pin pose in ref that is actually used,
%                                for example the average of the rows.
%
%   Output:
%       uncertainty - Struct with fields:
%                       covariance       - 6x6, fitCovariance + spreadCovariance;
%                       fitCovariance    - 6x6, from the marker noise alone;
%                       spreadCovariance - 6x6, scatter of the rows around
%                                          T_PIN_REF (zero with one row);
%                       sigmaMm          - pooled marker noise (mm);
%                       rowCount         - number of rows pooled (N);
%                       pivotPointRef    - 3x1 pivot of the six values (mm, ref).

% The number of rows behind the pose decides how the residuals are pooled
% and how many row poses contribute to the spread, so it is read first.
rowCount = size(T_pin_ref_rows, 3);

%% Place the CT markers where the used pose puts them
% Both covariance terms are expressed about the markers' own centre, so the
% first step is to find that centre in ref. The CT marker centres are moved
% with the same chain the pipeline uses for the bone mesh,
% T_CT_ref = T_pin_ref / T_pin_CT, and their mean becomes the pivot.
T_CT_ref      = T_pin_ref / pin.T_pin_CT;
markersRef    = applyRigidTransform(pin.marker_centroids.', T_CT_ref);   % 4x3
pivotPointRef = mean(markersRef, 1).';

%% Fit term, part 1: how noisy are the markers?
% The leftover distances of the marker fit tell how far the measured markers
% sit from the CT model, which is the noise the pose has to live with. One
% fit of 4 markers has 12 measured coordinates but uses 6 of them up to find
% the pose, so only 6 per row are free to show noise. Dividing the summed
% squares by 6 per row, rather than by 12, corrects for that and gives the
% noise per coordinate. All rows are pooled into one sigma.
sumOfSquaredResiduals = sum(markerFitResidualsRows(:) .^ 2);
sigmaMm = sqrt(sumOfSquaredResiduals / (6 * rowCount));

%% Fit term, part 2: how strongly does each wiggle move the markers?
% Knowing the noise is not enough: what matters is how much a given wiggle
% would disturb the markers. A small wiggle [v; w] moves marker i by about
% v + w x d_i, where d_i is the marker's offset from the pivot. A shift moves
% every marker equally, while a rotation moves each marker by its lever arm
% d_i. Writing this for all four markers stacks into a 12x6 matrix J, where
% column k says how far the markers move per unit of wiggle k.
J = zeros(3 * size(markersRef, 1), 6);
for markerIndex = 1:size(markersRef, 1)
    d = markersRef(markerIndex, :).' - pivotPointRef;
    rows = 3 * markerIndex - 2 : 3 * markerIndex;
    J(rows, :) = [eye(3), -skewMatrix(d)];
end

%% Fit term, part 3: from marker sensitivity to pose uncertainty
% A wiggle that moves the markers a lot is tightly pinned down, because the
% fit would notice it, while a wiggle that barely moves them can be large
% unnoticed. J'J measures that "noticeability" for every combination of
% wiggles, so its inverse, scaled by the noise sigma^2, is the covariance of
% the fitted pose. This is the standard least-squares result. For a cluster
% of a few centimetres, the rotations come out loosely pinned, which is
% exactly what makes the far-away bone surface move.
fitCovariance = sigmaMm ^ 2 * inv(J.' * J);  %#ok<MINV> % the covariance itself is needed, not a solve

%% Spread term: how much the rows scatter around the used pose
% The fit term covers one fitted pose; when several rows were averaged, the
% bones may also have moved slightly between them. Each row pose is
% therefore written as a wiggle away from the used pose, in the same
% six-value convention and about the same pivot, and the mean of their
% outer products is the spread. A single row gives a wiggle of zero.
spreadCovariance = zeros(6);
for rowIndex = 1:rowCount
    rowWiggle = TMatrixToStateVector(T_pin_ref_rows(:, :, rowIndex), T_pin_ref, pivotPointRef);
    spreadCovariance = spreadCovariance + rowWiggle * rowWiggle.' / rowCount;
end

%% Return both terms and their sum
% The two terms describe independent effects, so they simply add. They are
% also returned separately, so a report can show which one dominates.
uncertainty = struct( ...
    'covariance', fitCovariance + spreadCovariance, ...
    'fitCovariance', fitCovariance, ...
    'spreadCovariance', spreadCovariance, ...
    'sigmaMm', sigmaMm, ...
    'rowCount', rowCount, ...
    'pivotPointRef', pivotPointRef);
end


function S = skewMatrix(d)
%SKEWMATRIX Matrix form of the cross product: S * w equals cross(d, w).
% Writing the cross product as a matrix lets the rotation part of a marker's
% movement, w x d = -(d x w) = -S * w, sit next to the shift part in J.
S = [0,    -d(3),  d(2); ...
     d(3),  0,    -d(1); ...
    -d(2),  d(1),  0];
end
