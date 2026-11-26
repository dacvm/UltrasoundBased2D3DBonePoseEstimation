function [T_source_target, fitRms, pointResiduals] = fitRigidTransform(sourcePoints, targetPoints)
%FITRIGIDTRANSFORM Find the rigid transform that best maps one point set onto another.
%   [T_SOURCE_TARGET, FITRMS, POINTRESIDUALS] = FITRIGIDTRANSFORM(SOURCEPOINTS, TARGETPOINTS)
%   finds the rotation and translation that move SOURCEPOINTS as close as
%   possible to TARGETPOINTS, in the least-squares sense (Kabsch method).
%   Row k of both arrays must be the same physical point.
%
%   Why it is needed:
%   A tracked rigid body is a set of markers whose positions we know in one
%   frame (for example the CT marker centres) and measure in another (the
%   camera frame). Fitting one set onto the other gives the pose of the body
%   directly from the markers, without relying on a template stored in the
%   tracking software. The leftover distances show how well the two marker
%   sets agree, so the fit doubles as a quality check.
%
%   How it works:
%   1. Shift both point sets so their centroids sit at the origin. The best
%      rotation can then be found without worrying about translation.
%   2. The SVD of the 3x3 cross-covariance matrix gives the best rotation.
%      A sign correction keeps it a proper rotation (determinant +1), never
%      a mirror image.
%   3. The translation then moves the rotated source centroid onto the
%      target centroid.
%
%   Inputs:
%       sourcePoints    - N-by-3 points in the source frame. N must be at
%                         least 3 and the points must not lie on one line.
%       targetPoints    - N-by-3 points in the target frame, in the same row
%                         order as SOURCEPOINTS.
%
%   Outputs:
%       T_source_target - 4x4 rigid transform with column vectors:
%                         p_target = T_source_target * p_source.
%       fitRms          - Root-mean-square distance between the transformed
%                         source points and the target points.
%       pointResiduals  - N-by-1 distance of each transformed source point to
%                         its target point, in the same units as the inputs.

sourcePoints = double(sourcePoints);
targetPoints = double(targetPoints);

%% 1. Remove the centroids
% After centring, the two sets differ only by a rotation (plus noise).
sourceCentroid = mean(sourcePoints, 1);
targetCentroid = mean(targetPoints, 1);
sourceCentred  = sourcePoints - sourceCentroid;
targetCentred  = targetPoints - targetCentroid;

%% 2. Best rotation from the SVD
% The cross-covariance matrix collects how the centred source coordinates
% line up with the centred target coordinates. Its SVD gives the rotation
% that maximises this alignment.
crossCovariance = sourceCentred.' * targetCentred;
[U, ~, V] = svd(crossCovariance);

% If the points fit better as a mirror image, det(V*U') is -1. Flipping the
% last singular direction turns the result back into a proper rotation.
mirrorCorrection = diag([1, 1, sign(det(V * U.'))]);
rotation = V * mirrorCorrection * U.';

%% 3. Translation and the full 4x4 transform
translation = targetCentroid.' - rotation * sourceCentroid.';
T_source_target = [rotation, translation; 0, 0, 0, 1];

%% Leftover distances
% These say how well the two point sets really are the same rigid shape.
fittedPoints   = applyRigidTransform(sourcePoints, T_source_target);
pointResiduals = vecnorm(fittedPoints - targetPoints, 2, 2);
fitRms         = sqrt(mean(pointResiduals .^ 2));
end
