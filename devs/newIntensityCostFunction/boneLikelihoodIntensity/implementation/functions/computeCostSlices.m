function slices = computeCostSlices(costFunction, translationRangeMm, rotationRangeDeg, pointsPerSlice)
%COMPUTECOSTSLICES Score a cost along each of the six pose axes around pose zero.
% The optimizer only sees one number per candidate pose. A cost slice moves
% the bone along one optimizer axis while the other five stay at zero, and
% records the cost at each step. A smooth valley with its bottom at the
% right pose is what an optimizer needs; flat stretches, steps or a valley
% in the wrong place explain why a search gets stuck or ends off target.
%
% This is the slice loop of examples/example_costFunctionInAction.m (STEP
% 4), moved into a function so several demos can slice several cost
% variants the same way. That example stays untouched during development;
% in the move phase it can call this function instead.
%
% Every slice point is one full cost evaluation, and the poses are
% independent of each other, so they are scored with parfor. Without the
% Parallel Computing Toolbox, parfor simply runs as a normal loop.
%
% Inputs:
%   costFunction       - Handle that takes a 6-by-1 pose vector and returns
%                        the cost, for example
%                        @(poseVector) cost_intensityLine(poseVector, data, config).
%                        Pose zero is data.T_CT_ref_initial; to slice around
%                        another pose, recentre data first (recentreDataOnPose).
%   translationRangeMm - The three shift slices run from -range to +range, mm.
%   rotationRangeDeg   - The three turn slices run from -range to +range, deg.
%   pointsPerSlice     - Number of poses per slice. An odd number keeps pose
%                        zero as one of the points.
%
% Output:
%   slices - Struct with fields
%              axisNames      - 1-by-6 cell of axis labels for plots.
%              offsetsPerAxis - 6-by-pointsPerSlice offsets: mm in rows 1-3,
%                               degrees in rows 4-6.
%              costPerAxis    - 6-by-pointsPerSlice cost values.

% The pose vector is [vx; vy; vz; wx; wy; wz]: shifts of the pivot in mm
% along the ref axes, then a rotation vector in radians about the pivot.
% The offsets are kept in mm and degrees because those are easier to read.
axisNames = {'shift x (mm)', 'shift y (mm)', 'shift z (mm)', ...
             'turn about x (deg)', 'turn about y (deg)', 'turn about z (deg)'};
offsetsPerAxis = [repmat(linspace(-translationRangeMm, translationRangeMm, pointsPerSlice), 3, 1); ...
                  repmat(linspace(-rotationRangeDeg,   rotationRangeDeg,   pointsPerSlice), 3, 1)];

% All 6 x pointsPerSlice poses are listed as columns of one matrix first,
% so a single parfor loop can score them in any order. Each pose has one
% nonzero entry: its offset on its own axis, with turns converted to the
% radians the optimizer uses.
nPoses      = 6 * pointsPerSlice;
poseVectors = zeros(6, nPoses);
for axisIndex = 1:6
    for pointIndex = 1:pointsPerSlice
        poseIndex = sub2ind([6, pointsPerSlice], axisIndex, pointIndex);
        offset    = offsetsPerAxis(axisIndex, pointIndex);
        if axisIndex <= 3
            poseVectors(axisIndex, poseIndex) = offset;
        else
            poseVectors(axisIndex, poseIndex) = deg2rad(offset);
        end
    end
end

% Scoring is the slow part. Each worker evaluates its own poses and writes
% the result at the pose's own index, so the order of the workers does not
% matter.
costPerPose = zeros(1, nPoses);
parfor poseIndex = 1:nPoses
    costPerPose(poseIndex) = costFunction(poseVectors(:, poseIndex));
end

% sub2ind above numbered the poses column by column through a
% 6-by-pointsPerSlice grid, so reshaping puts every cost back on its axis
% row and slice column.
slices.axisNames      = axisNames;
slices.offsetsPerAxis = offsetsPerAxis;
slices.costPerAxis    = reshape(costPerPose, 6, pointsPerSlice);
end
