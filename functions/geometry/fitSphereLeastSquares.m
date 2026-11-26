function [sphereCenter, sphereRadius, fitRms] = fitSphereLeastSquares(points)
%FITSPHERELEASTSQUARES Fit one sphere to 3D points by least squares.
%   [SPHERECENTER, SPHERERADIUS, FITRMS] = FITSPHERELEASTSQUARES(POINTS)
%   finds the sphere whose surface lies closest to all POINTS. It minimises
%   the sum of squared distances between each point and the sphere surface.
%
%   Why it is needed:
%   Optical-marker centres are measured from CT marker meshes. A random fit
%   such as RANSAC (pcfitsphere) gives a slightly different centre on every
%   run. This fit uses every point and no randomness, so the same mesh always
%   gives the same centre. It needs base MATLAB only.
%
%   How it works:
%   1. An algebraic fit gives a first centre and radius from one linear
%      solve. It is fast and exact for perfect spheres, but it weights
%      points unevenly when the data contain noise.
%   2. Gauss-Newton iterations then refine centre and radius so that the
%      true point-to-surface distances become as small as possible.
%
%   Input:
%       points       - N-by-3 numeric array of [x y z] surface points, for
%                      example the vertices of a marker STL. N must be at
%                      least 4 and the points must not all lie on one plane.
%
%   Outputs:
%       sphereCenter - 1-by-3 sphere centre, in the same units as POINTS.
%       sphereRadius - Scalar sphere radius, in the same units as POINTS.
%       fitRms       - Root-mean-square distance between the points and
%                      the fitted sphere surface. Small values mean the
%                      points really lie on a sphere.

points = double(points);

%% Algebraic first guess
% Every point on a sphere satisfies |p - c|^2 = r^2. Expanding this gives
%   x^2 + y^2 + z^2 = 2*cx*x + 2*cy*y + 2*cz*z + (r^2 - |c|^2),
% which is linear in the four unknowns [cx, cy, cz, r^2 - |c|^2].
% One backslash solve therefore gives a starting centre and radius.
designMatrix   = [2 * points, ones(size(points, 1), 1)];
squaredNorms   = sum(points .^ 2, 2);
linearSolution = designMatrix \ squaredNorms;
sphereCenter   = linearSolution(1:3).';
sphereRadius   = sqrt(linearSolution(4) + sum(sphereCenter .^ 2));

%% Geometric refinement with Gauss-Newton
% The quantity we really want small is each point's distance to the sphere
% surface: residual_i = |p_i - c| - r. Each iteration linearises these
% residuals around the current centre and radius and solves for the update.
% A marker mesh starts very close to the answer, so a few steps are enough;
% the loop stops early once the update is negligibly small.
maximumIterations = 20;
stepTolerance     = 1e-10;

for iteration = 1:maximumIterations
    offsets   = points - sphereCenter;
    distances = vecnorm(offsets, 2, 2);
    residuals = distances - sphereRadius;

    % Derivatives of each residual: moving the centre changes the distance
    % along the unit direction from point to centre, and a larger radius
    % lowers every residual by the same amount.
    jacobian     = [-offsets ./ distances, -ones(size(points, 1), 1)];
    update       = -(jacobian \ residuals);

    % Update the sphese center and radius
    sphereCenter = sphereCenter + update(1:3).';
    sphereRadius = sphereRadius + update(4);

    % Breaking flag
    if norm(update) < stepTolerance
        break;
    end
end

% Report how far the points lie from the final sphere surface.
finalResiduals = vecnorm(points - sphereCenter, 2, 2) - sphereRadius;
fitRms = sqrt(mean(finalResiduals .^ 2));
end
