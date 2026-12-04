function costPerPose = evaluateCostAtPoses(costFunction, poseVectors)
%EVALUATECOSTATPOSES Score a cost at a list of poses, in parallel.
% Inspecting a cost means scoring it at many poses (slices along the pose
% axes, or a path between two poses). Every score is one full cost
% evaluation, about a second on m05, and the poses are independent of each
% other, so they are scored with parfor. Without the Parallel Computing
% Toolbox, parfor simply runs as a normal loop.
%
% Inputs:
%   costFunction - Handle that takes a 6-by-1 pose vector and returns the
%                  cost, for example
%                  @(poseVector) cost_intensityBoneLikelihood(poseVector, data, config).
%   poseVectors  - 6-by-N matrix, one pose vector per column.
%
% Output:
%   costPerPose  - 1-by-N costs, in the order of the columns of poseVectors.

nPoses      = size(poseVectors, 2);
costPerPose = zeros(1, nPoses);

% Each worker writes its result at the pose's own index, so the order in
% which the workers finish does not matter.
parfor poseIndex = 1:nPoses
    costPerPose(poseIndex) = costFunction(poseVectors(:, poseIndex));
end
end
