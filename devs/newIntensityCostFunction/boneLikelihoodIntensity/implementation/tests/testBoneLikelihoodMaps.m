function tests = testBoneLikelihoodMaps
%TESTBONELIKELIHOODMAPS Test the per-image bone-likelihood maps on synthetic images.
% The map function turns each ultrasound image into scores in [0, 1]. The
% tests use small synthetic images whose answers can be worked out by
% hand, so they need no data files and no ground truth. They follow the
% test plan in ../../notes.md (tests 1 to 6 and 11). The Gaussian blur copy
% that the maps are built on is tested here too.
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase) %#ok<INUSD>
%SETUPONCE Put the framework and the dev functions on the path.
% The tests live in implementation/tests/, next to implementation/functions/,
% and four folders below the project root.

testsFolder          = fileparts(mfilename('fullpath'));
implementationFolder = fileparts(testsFolder);
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));
end


%% GAUSSIAN BLUR

function testBlurMatchesFrameworkBlur(testCase)
%TESTBLURMATCHESFRAMEWORKBLUR The dev blur must equal the framework blur.
% With the same sigma in mm on both axes, blurImageWithGaussian must give
% exactly what smoothUltrasoundImages gives, so swapping one for the other
% in the move phase changes nothing.

% Non-square pixels (0.2 mm wide, 0.1 mm high) and a random image make any
% swapped axis or wrong scale show up.
plane   = struct('W', 10, 'H', 10, 'nCols', 50, 'nRows', 100, 'image', rand(50, 100) * 255);
sigmaMm = 0.7;

expected = smoothUltrasoundImages(plane, sigmaMm);
actual   = blurImageWithGaussian(plane.image, sigmaMm / 0.2, sigmaMm / 0.1);

verifyEqual(testCase, actual, expected{1}, 'AbsTol', 1e-10);
end


function testBlurAlongDepthOnlyKeepsSidewaysPattern(testCase)
%TESTBLURALONGDEPTHONLYKEEPSSIDEWAYSPATTERN A depth-only blur must not mix columns.
% The reflection score blurs along depth only. An image that changes only
% across the width (every column constant along depth) must come out
% unchanged, also at the top and bottom borders.

columnLevels = (1:40).';                       % one level per column
image        = repmat(columnLevels, 1, 60);    % [column, row]: constant along depth

blurred = blurImageWithGaussian(image, 0, 3);

verifyEqual(testCase, blurred, image, 'AbsTol', 1e-10);
end


%% REFLECTION SCORE R

function testLevelsAreMedianAndPeakPercentile(testCase)
%TESTLEVELSAREMEDIANANDPEAKPERCENTILE b and p must come from the image itself.
% In the test image most pixels are background (16) and 5% are full
% echoes (255), so the median is 16 and the 99.9th percentile is 255.

maps = computeBoneLikelihoodMaps(makeReflectionTestPlane(), defaultBoneLikelihoodSettings());

verifyEqual(testCase, maps.backgroundLevel, 16);
verifyEqual(testCase, maps.echoPeakLevel, 255);
end


function testThickBandScoresOneAndThinLineAboutTauOverH(testCase)
%TESTTHICKBANDSCORESONEANDTHINLINEABOUTTAUOVERH R must tell thick echoes from thin lines.
% With sigma_d = h / sqrt(2 pi) the depth average gives, at the peak:
%   - a band at least 2h thick: R of about 1;
%   - a band exactly h thick: R = erf(h / (2 sqrt(2) sigma_d)), about 0.79;
%   - a line of thickness tau much smaller than h: R of about tau / h.
% The test image holds all three, in separate columns, at the same
% brightness (255), so only their thickness differs.

settings = defaultBoneLikelihoodSettings();
plane    = makeReflectionTestPlane();
maps     = computeBoneLikelihoodMaps(plane, settings);

hMm           = settings.boneEchoThicknessMm;
pixelHeightMm = plane.H / plane.nRows;
depthSigmaMm  = hMm / sqrt(2 * pi);

thickBandPeak = max(maps.reflectionScore(10, :));
hBandPeak     = max(maps.reflectionScore(35, :));
thinLinePeak  = max(maps.reflectionScore(25, :));

verifyGreaterThan(testCase, thickBandPeak, 0.999);
verifyEqual(testCase, hBandPeak, erf(hMm / (2 * sqrt(2) * depthSigmaMm)), 'AbsTol', 0.02);
verifyEqual(testCase, thinLinePeak, pixelHeightMm / hMm, 'RelTol', 0.03);
end


function testReflectionScoreHasImageSizeAndUnitRange(testCase)
%TESTREFLECTIONSCOREHASIMAGESIZEANDUNITRANGE R must match the image and lie in [0, 1].
% The cost reads R with the same pixel positions as the image, so the two
% must have the same [column, row] size. Noise below the background and
% saturated echoes must be clipped into [0, 1].

plane       = makeReflectionTestPlane();
plane.image = plane.image + 40 * randn(size(plane.image));   % values below 0 and above 255
maps        = computeBoneLikelihoodMaps(plane, defaultBoneLikelihoodSettings());

verifyEqual(testCase, size(maps.reflectionScore), size(plane.image));
verifyGreaterThanOrEqual(testCase, min(maps.reflectionScore(:)), 0);
verifyLessThanOrEqual(testCase, max(maps.reflectionScore(:)), 1);
end


%% NOTHING-BELOW SCORE S AND BONE LIKELIHOOD B

function testOneFullEchoBelowGivesZeroAndBackgroundGivesOne(testCase)
%TESTONEFULLECHOBELOWGIVESZEROANDBACKGROUNDGIVESONE The tissue level must be one full echo.
% Test 11 of the plan. With rows of 1/16 mm, h = 0.5 mm (8 rows),
% g = 3 mm (48 rows) and L = 6 mm (96 rows), every length is a whole
% number of rows, so the window mean is exact. A window holding one echo
% of thickness h at level p must give mu = t and so S = 0; a window of
% pure background must give S = 1.

settings = defaultBoneLikelihoodSettings();
settings.boneEchoThicknessMm = 0.5;

% Column 1 has one full echo (8 rows at 255) inside the window of the
% pixel in row 50, whose window holds rows 99 to 194. Column 2 has only
% background there. Columns 11-30 hold a large bright block that sets
% p = 255 (3% of the pixels) without touching columns 1 and 2.
image = 16 * ones(40, 320);
image(1, 140:147)    = 255;
image(11:30, 250:270) = 255;
plane = makeTestPlane(image, 1 / 16);

maps = computeBoneLikelihoodMaps(plane, settings);

expectedTissueLevel = 16 + (255 - 16) * 0.5 / 6;
verifyEqual(testCase, maps.tissueLevel, expectedTissueLevel, 'AbsTol', 1e-12);
verifyEqual(testCase, maps.nothingBelowScore(1, 50), 0, 'AbsTol', 1e-12);
verifyEqual(testCase, maps.nothingBelowScore(2, 50), 1, 'AbsTol', 1e-12);
end


function testGapSkipsTrailingEchoes(testCase)
%TESTGAPSKIPSTRAILINGECHOES A large enough gap must keep the bone's S near 1.
% Test 3 of the plan. A 1 mm bone band at 5 mm depth is followed by a
% full trailing echo 2 mm below it. With g = 1 mm the trailing echo lies in
% the window and S of the bone drops to about 0; with g = 3 mm the window
% starts below it and S of the bone is back at 1.

% Rows of 1/16 mm. The bone band is rows 81-96 (5-6 mm deep), the
% trailing echo rows 113-120 (7-7.5 mm). Columns 11-30 set p = 255.
image = 16 * ones(40, 320);
image(1, 81:96)       = 255;
image(1, 113:120)     = 255;
image(11:30, 250:270) = 255;
plane = makeTestPlane(image, 1 / 16);

settings = defaultBoneLikelihoodSettings();
settings.belowGapMm = 1;
mapsSmallGap = computeBoneLikelihoodMaps(plane, settings);
settings.belowGapMm = 3;
mapsLargeGap = computeBoneLikelihoodMaps(plane, settings);

boneRow = 88;   % middle of the bone band
verifyLessThan(testCase, mapsSmallGap.nothingBelowScore(1, boneRow), 0.1);
verifyEqual(testCase, mapsLargeGap.nothingBelowScore(1, boneRow), 1, 'AbsTol', 1e-12);
end


function testWindowCutByImageBottom(testCase)
%TESTWINDOWCUTBYIMAGEBOTTOM A cut window must use the rows inside the image, or give S = 1.
% Test 4 of the plan, with rows of 1/16 mm, h = 0.5 mm, g = 3 mm and
% L = 6 mm in an image 20 mm (320 rows) deep:
%   - the pixel in row 192 (12 mm) has its window cut from 96 to 80 rows
%     (rows 241-320, 5 mm, longer than L_min = 3 mm). A 4-row echo in it
%     gives mu - b = (p - b) * 4/80 and S = 1 - (4/80) / (0.5/6) = 0.4. A
%     window divided by its full length (96 rows) would give 0.5 instead;
%   - the pixel in row 256 (16 mm) has only 1 mm of window left, so it
%     gets S = 1 even with a full echo in that last millimetre.

settings = defaultBoneLikelihoodSettings();
settings.boneEchoThicknessMm = 0.5;

image = 16 * ones(40, 320);
image(1, 250:253)     = 255;   % 4-row echo in the cut window of row 192
image(2, 310:317)     = 255;   % full echo in the last millimetre below row 256
image(11:30, 100:120) = 255;   % sets p = 255
plane = makeTestPlane(image, 1 / 16);

maps = computeBoneLikelihoodMaps(plane, settings);

verifyEqual(testCase, maps.nothingBelowScore(1, 192), 0.4, 'AbsTol', 1e-12);
verifyEqual(testCase, maps.nothingBelowScore(2, 256), 1);
end


function testBoneScoresHigherThanLayerAboveIt(testCase)
%TESTBONESCORESHIGHERTHANLAYERABOVEIT B must prefer the bone over a bright layer above it.
% Test 2 of the plan. A bright layer line 5 mm above the bone is as bright
% as the bone, so R alone cannot tell them apart. The bone echo lies in
% the window of the layer, so the layer gets S of about 0; the bone has
% background below it and keeps S = 1. B must therefore be clearly higher
% on the bone.

% Rows of 1/16 mm: a 0.5 mm layer at 5 mm depth (rows 81-88) and a 1 mm
% bone band at 10 mm depth (rows 161-176), both at 255. Columns 11-30 set
% p = 255.
image = 16 * ones(40, 400);
image(1, 81:88)       = 255;
image(1, 161:176)     = 255;
image(11:30, 300:320) = 255;
plane = makeTestPlane(image, 1 / 16);

maps = computeBoneLikelihoodMaps(plane, defaultBoneLikelihoodSettings());

layerPeak = max(maps.boneLikelihood(1, 75:95));
bonePeak  = max(maps.boneLikelihood(1, 155:180));
verifyGreaterThan(testCase, bonePeak, 0.95);
verifyLessThan(testCase, layerPeak, 0.05);
end


function testAllMapsHaveImageSizeAndUnitRange(testCase)
%TESTALLMAPSHAVEIMAGESIZEANDUNITRANGE R, S and B must match the image and lie in [0, 1].
% Test 5 of the plan, on a noisy image with values outside 0-255, and B
% must be exactly R .* S.

plane       = makeReflectionTestPlane();
plane.image = plane.image + 40 * randn(size(plane.image));
maps        = computeBoneLikelihoodMaps(plane, defaultBoneLikelihoodSettings());

for mapName = ["reflectionScore", "nothingBelowScore", "boneLikelihood"]
    verifyEqual(testCase, size(maps.(mapName)), size(plane.image), mapName);
    verifyGreaterThanOrEqual(testCase, min(maps.(mapName)(:)), 0, mapName);
    verifyLessThanOrEqual(testCase, max(maps.(mapName)(:)), 1, mapName);
end
verifyEqual(testCase, maps.boneLikelihood, maps.reflectionScore .* maps.nothingBelowScore);
end


%% REACH MAP B_HAT

function testReachOffKeepsTheSharpMap(testCase)
%TESTREACHOFFKEEPSTHESHARPMAP sigma_r = 0 must give B_hat = B, stored as single.
% The "off" value is the baseline for comparisons, so it must change
% nothing but the storage type.

settings = defaultBoneLikelihoodSettings();
settings.reachSigmaMm = 0;
maps = computeBoneLikelihoodMaps(makeReflectionTestPlane(), settings);

verifyClass(testCase, maps.reachMap, 'single');
verifyEqual(testCase, maps.reachMap, single(maps.boneLikelihood));
end


function testReachMapPeaksAtOneAndReachesBesideTheBone(testCase)
%TESTREACHMAPPEAKSATONEANDREACHESBESIDETHEBONE B_hat must reach out and keep a peak of 1.
% A 1 mm bone band at 10-11 mm depth runs across the whole image. B is
% about 0 at 8 mm depth, 2.5 mm from the band centre. After the reach blur
% (sigma_r = 1.5 mm) and the rescale, the peak must be exactly 1 and the
% pixel at 8 mm must read a clear part of it (about exp(-2.5^2 / (2 * 1.5^2)),
% 0.25), so a predicted line 2 mm off the bone still points toward it.

image = 16 * ones(40, 400);
image(:, 161:176) = 255;                 % rows of 1/16 mm: 10-11 mm deep
plane = makeTestPlane(image, 1 / 16);

settings = defaultBoneLikelihoodSettings();
settings.reachSigmaMm = 1.5;
maps = computeBoneLikelihoodMaps(plane, settings);

rowAt8Mm = 128;
verifyEqual(testCase, max(maps.reachMap(:)), single(1));
verifyLessThan(testCase, maps.boneLikelihood(20, rowAt8Mm), 0.01);
verifyGreaterThan(testCase, maps.reachMap(20, rowAt8Mm), single(0.15));
end


%%

function plane = makeTestPlane(image, pixelHeightMm)
%MAKETESTPLANE Wrap a synthetic [column, row] image into a minimal plane struct.
% image is the synthetic image and pixelHeightMm its row height. The width
% (0.1 mm per column) does not matter for R and S, which look along depth
% only.

[nCols, nRows] = size(image);
plane = struct('W', 0.1 * nCols, 'H', pixelHeightMm * nRows, 'nCols', nCols, 'nRows', nRows, 'image', image);
end


function plane = makeReflectionTestPlane()
%MAKEREFLECTIONTESTPLANE Synthetic image with a thick band, a thin line and an h-thick band.
% The image is 40 columns by 400 rows of 0.05 mm (20 mm deep), background
% 16, stored as [column, row] like the real images. Only the fields the
% map function reads are set, which also shows that the maps need nothing
% but the image and its size.
%   columns  1-20: a 2 mm band at 255 (rows 101-140), 5% of all pixels;
%   columns 21-30: a one-row line at 255 (row 200), tau = 0.05 mm;
%   columns 31-40: a 0.4 mm band at 255 (rows 251-258), exactly h thick.

image = 16 * ones(40, 400);
image(1:20, 101:140)  = 255;
image(21:30, 200)     = 255;
image(31:40, 251:258) = 255;

plane = struct('W', 4, 'H', 20, 'nCols', 40, 'nRows', 400, 'image', image);
end
