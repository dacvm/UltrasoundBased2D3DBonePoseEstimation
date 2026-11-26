function tests = testComputeIntersectionDepthBand
%TESTCOMPUTEINTERSECTIONDEPTHBAND Test the uncertainty band around the intersection line.
% The band in the browser shows how far the predicted bone surface could move
% because the bone pose is uncertain. These tests use a flat bone slab under
% a synthetic image, where the correct band is known exactly: a pure shift
% gives a constant width, and a tilt about a far pivot gives a width that
% grows with distance from the pivot. The tilt test fails if the wiggle is
% applied about the wrong point, which is the mistake most likely to look
% plausible on real data.
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase) %#ok<INUSD>
%SETUPONCE Put the shared functions on the path.
% testCase is unused. This function has no output.

testFilePath = mfilename('fullpath');
projectRoot = fileparts(fileparts(fileparts(fileparts(testFilePath))));
addpath(genpath(fullfile(projectRoot, 'functions')));
end


function testShiftGivesConstantBand(testCase)
%TESTSHIFTGIVESCONSTANTBAND A depth shift of 0.5 mm sd gives +-0.98 mm everywhere.
% The slab top lies 20 mm below the image top, so the line sits at that depth
% in every column. Only the shift along ref z (the depth direction) is
% uncertain, so the half width is 1.96 * 0.5 mm in every column.
% testCase supplies verification methods. This function has no output.

[meshCT, plane] = makeSlabAndImage(20);
covariance = diag([0, 0, 0.5 ^ 2, 0, 0, 0]);

band = computeIntersectionDepthBand(meshCT, eye(4), covariance, [0; 0; -20], plane, 0.95, 25);

testCase.verifyTrue(band.isValid);
testCase.verifyEqual(band.status, "Valid");
testCase.verifyEqual(band.columns, 1:plane.nCols);
dv = plane.H / plane.nRows;
testCase.verifyEqual(band.depthRow, (20 / dv + 1) * ones(1, plane.nCols), 'AbsTol', 1e-9);
testCase.verifyEqual(band.halfWidthMm, 1.959964 * 0.5 * ones(1, plane.nCols), 'AbsTol', 1e-5);
testCase.verifyEqual(band.medianWidthMm, 2 * 1.959964 * 0.5, 'AbsTol', 1e-5);
testCase.verifyEqual(band.upperRow, band.depthRow - band.halfWidthMm / dv, 'AbsTol', 1e-9);
testCase.verifyEqual(band.lowerRow, band.depthRow + band.halfWidthMm / dv, 'AbsTol', 1e-9);
end


function testTiltAboutFarPivotGrowsWithDistance(testCase)
%TESTTILTABOUTFARPIVOTGROWSWITHDISTANCE A tilt widens the band away from its pivot.
% The slab turns about an axis through a pivot 200 mm to the left of the
% image, like a bone turning about its pin. A rotation sd of 0.5 deg then
% moves the surface by 0.5 deg * (200 mm + u) at image position u, so the
% half width is 1.96 times that. Turning about the wrong point (for example
% the ref origin) would give clearly different widths.
% testCase supplies verification methods. This function has no output.

[meshCT, plane] = makeSlabAndImage(20);
rotationSd = deg2rad(0.5);
covariance = diag([0, 0, 0, 0, rotationSd ^ 2, 0]);   % about ref y, the image normal
pivotPointRef = [-200; 0; -20];

band = computeIntersectionDepthBand(meshCT, eye(4), covariance, pivotPointRef, plane, 0.95, 25);

du = plane.W / plane.nCols;
u = (band.columns - 1) * du;
expectedHalfWidthMm = 1.959964 * rotationSd * (u + 200);
testCase.verifyTrue(band.isValid);
testCase.verifyEqual(band.halfWidthMm, expectedHalfWidthMm, 'RelTol', 1e-3);
end


function testZeroCovarianceGivesZeroWidth(testCase)
%TESTZEROCOVARIANCEGIVESZEROWIDTH A certain pose gives a band of zero width.
% testCase supplies verification methods. This function has no output.

[meshCT, plane] = makeSlabAndImage(20);

band = computeIntersectionDepthBand(meshCT, eye(4), zeros(6), [0; 0; 0], plane, 0.95, 25);

testCase.verifyTrue(band.isValid);
testCase.verifyEqual(band.halfWidthMm, zeros(1, plane.nCols));
end


function testNoIntersectionIsInvalid(testCase)
%TESTNOINTERSECTIONISINVALID A bone below the image gives no band, with a reason.
% The slab top lies 60 mm deep, below the 40 mm image.
% testCase supplies verification methods. This function has no output.

[meshCT, plane] = makeSlabAndImage(60);

band = computeIntersectionDepthBand(meshCT, eye(4), diag([0, 0, 1, 0, 0, 0]), [0; 0; 0], plane, 0.95, 25);

testCase.verifyFalse(band.isValid);
testCase.verifyEqual(band.status, "Invalid: no probe-facing intersection for the nominal pose.");
testCase.verifyTrue(isnan(band.medianWidthMm));
testCase.verifyEmpty(band.columns);
end


%% Local helpers

function [meshCT, plane] = makeSlabAndImage(topDepthMm)
%MAKESLABANDIMAGE A flat bone slab and an image looking straight down onto it.
% topDepthMm - Depth of the slab top below the image's top edge (mm).
% meshCT     - triangulation of a closed box; CT equals ref in these tests.
% plane      - Image plane: 30 mm wide along ref x, 40 mm deep along -z,
%              60 columns by 80 rows, top-left corner at the ref origin.

top = -topDepthMm;
[x, y, z] = ndgrid([-300, 300], [-100, 100], [top - 60, top]);
corners = [x(:), y(:), z(:)];
% The 12 triangles of a box whose corners are ordered by ndgrid (x fastest).
faces = [1 2 4; 1 4 3; 5 6 8; 5 8 7; 1 2 6; 1 6 5; ...
         3 4 8; 3 8 7; 1 3 7; 1 7 5; 2 4 8; 2 8 6];
meshCT = triangulation(faces, corners);

plane = struct( ...
    'p0', [0; 0; 0], ...
    'ex', [1; 0; 0], ...
    'ey', [0; 0; -1], ...
    'n',  [0; 1; 0], ...
    'W', 30, 'H', 40, 'nRows', 80, 'nCols', 60);
end
