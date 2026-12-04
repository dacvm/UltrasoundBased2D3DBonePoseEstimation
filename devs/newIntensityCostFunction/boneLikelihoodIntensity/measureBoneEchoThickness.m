% MEASUREBONEECHOTHICKNESS Measure the bone echo thickness h along depth on real images (O5).
% h sets the depth smoothing of the reflection score R (sigma_d = h/sqrt(2 pi))
% and the tissue level t = b + (p - b) h / L of the nothing-below score S.
% It is a fixed, measured value, so this script measures it once on a
% recording session instead of a person picking profiles by hand.
%
% Method:
%   - Use the marker-based bone pose from the spatial-processing export (no
%     segmentation, no coarse registration) to predict where the bone
%     surface lies in each image and how squarely it faces the beam
%     (angle theta between surface normal and beam).
%   - Per image column keep the shallowest predicted surface point; the beam
%     does not reach surfaces behind the bone.
%   - In that column, find the brightest pixel within +-3 mm of the
%     predicted depth (the echo sits about 1 mm off the prediction).
%   - Measure the width where the brightness is above half height,
%     b + (peak - b)/2, walking up and down from the peak. b is the image
%     median. This is done on the stored image, clipping included, because
%     R reads the stored image.
%   - Use the points with theta < 10 deg for h: a tilted surface looks
%     thicker along the column than it is. Wider angle bins are reported to
%     show that effect.
%   - Two checks of what h means for the method: the half-height width of
%     other bright lines above the bone (at matched brightness), and the
%     nothing-below score S of bone echoes and of those lines, with the
%     decided h.
% Result (2026-12-04, m05): median width 0.43 mm (IQR 0.33-0.52; femur 0.40,
% tibia 0.45) square to the beam; no growth with tilt over 0-30 deg; clipped
% echoes 0.47 mm, unclipped 0.30 mm. Decided h = 0.4 mm (O5). At matched
% brightness the bone echo is as thick as other bright lines; it only looks
% thicker because it saturates. S separates them clearly (see the printout).
% See notes.md, "Echo thickness (answer to O5)".
% This script lives in devs/newIntensityCostFunction/boneLikelihoodIntensity/.

termFolder  = fileparts(mfilename('fullpath'));
projectRoot = fileparts(fileparts(fileparts(termFolder)));
addpath(genpath(fullfile(projectRoot, 'functions')));
s = load(fullfile(projectRoot, 'tools', 'ultrasoundSpatialProcessing', 'outputs', 'validSnapshots_20261130_124456.mat'), ...
    'validSnapshots', 'validBonePoses');

%% SETTINGS

cfg.intersection.normalFacingToleranceDeg = 30;   % the real facing cut; h uses only theta < 10 deg
cfg.logging.printEvaluationProgress = false;
spacingMm      = 0.1;    % sample spacing along the predicted line
searchMm       = 3;      % depth window around the prediction to find the echo peak
maxHalfWidthMm = 5;      % stop walking from the peak after this distance (no clear echo)
minContrast    = 0.3;    % keep echoes whose peak rises at least this fraction of (p - b) above b
squareAngleDeg = 10;     % "square to the beam" for the h estimate
decidedHMm     = 0.4;    % the value recorded in notes.md (measured median, rounded); used for the S check
windowMm       = 6;      % window length L of S (start of its sweep), for the tissue-level fraction h / L
angleBinEdges  = [0 5 10 15 20 30];

%% MEASURE THE HALF-HEIGHT WIDTH OF THE ECHO IN EVERY USABLE COLUMN

rec = struct('bone', {}, 'group', {}, 'angleDeg', {}, 'widthMm', {}, 'clipped', {}, 'trailing', {});
nRejected = 0; nTried = 0;
% For the comparison with other bright lines and the S check below, keep per
% echo: [peak, bottom row, width mm, b, p, pixel height, number of rows,
% index of its column profile].
boneEchoes = zeros(0, 8); layerEchoes = zeros(0, 8); columnProfiles = {};
for bonePose = s.validBonePoses.bonePoses
    T_CT_ref = bonePose.data(1).T_CT_ref;
    groups   = s.validSnapshots(strcmp({s.validSnapshots.bone}, bonePose.bone));
    for g = groups
        for k = 1:numel(g.data)
            plane = g.data(k).plane;
            img = double(plane.image);   % stored [column, row]: depth runs along dimension 2
            b = median(img(:));
            p = prctile(img(:), 99.9);
            pixelWidthMm  = plane.W / plane.nCols;
            pixelHeightMm = plane.H / plane.nRows;

            % Predicted probe-facing surface points with their incidence c.
            ev = computeProbeFacingPixelsForPose(bonePose.meshCT, plane, T_CT_ref, cfg);
            c  = ev.segmentFacingScore(ev.probeFacingSegmentMask);
            segmentsUV = ev.probeFacingSegmentsUV;
            sampleUV = zeros(0, 2); sampleC = zeros(0, 1);
            for q = 1:numel(segmentsUV)
                nPoints   = max(2, ceil(norm(segmentsUV{q}(2,:) - segmentsUV{q}(1,:)) / spacingMm) + 1);
                fractions = linspace(0, 1, nPoints).';
                sampleUV  = [sampleUV; segmentsUV{q}(1,:) + fractions .* (segmentsUV{q}(2,:) - segmentsUV{q}(1,:))]; %#ok<AGROW>
                sampleC   = [sampleC; repmat(c(q), nPoints, 1)];                                                     %#ok<AGROW>
            end
            if isempty(sampleUV), continue; end
            column = round(sampleUV(:,1) / pixelWidthMm + 0.5);
            row    = sampleUV(:,2) / pixelHeightMm + 0.5;
            inside = column >= 1 & column <= plane.nCols;
            column = column(inside); row = row(inside); sampleC = sampleC(inside);

            % One measurement per column, at the shallowest predicted surface point.
            for col = unique(column).'
                idx = find(column == col);
                [~, shallowest] = min(row(idx));
                m = idx(shallowest);
                nTried = nTried + 1;

                % Echo peak within the search window around the predicted depth.
                halfRows = round(searchMm / pixelHeightMm);
                rows = max(1, round(row(m)) - halfRows):min(plane.nRows, round(row(m)) + halfRows);
                profile = img(col, :);
                [peak, peakAt] = max(profile(rows));
                peakRow = rows(peakAt);
                if peak - b < minContrast * (p - b)
                    nRejected = nRejected + 1;   % no clear echo near the prediction
                    continue;
                end

                % Half-height width of the bone echo.
                halfLevel = b + (peak - b) / 2;
                maxSteps  = round(maxHalfWidthMm / pixelHeightMm);
                [top, bottom] = halfHeightEdges(profile, peakRow, halfLevel, maxSteps);
                if isnan(top) || isnan(bottom)
                    nRejected = nRejected + 1;   % echo does not fall to half height nearby
                    continue;
                end

                % A trailing echo is a second rise above half height within 3 mm below the echo.
                below = round(bottom) + 1:min(plane.nRows, round(bottom + 3 / pixelHeightMm));
                rec(end+1) = struct('bone', bonePose.bone, 'group', string(g.name), ...
                    'angleDeg', acosd(min(1, sampleC(m))), 'widthMm', (bottom - top) * pixelHeightMm, ...
                    'clipped', peak >= 250, 'trailing', any(profile(below) > halfLevel)); %#ok<SAGROW>
                boneEchoes(end+1, :) = [peak, bottom, (bottom - top) * pixelHeightMm, b, p, pixelHeightMm, plane.nRows, numel(columnProfiles) + 1]; %#ok<SAGROW>
                columnProfiles{end+1} = profile; %#ok<SAGROW>

                % Other bright lines in the same column, at least 3 mm above the bone echo
                % (and below the first 2 mm, where the probe face rings): local maxima over
                % +-0.5 mm with the same contrast rule as the bone echo.
                localRows = round(0.5 / pixelHeightMm);
                for r = round(2 / pixelHeightMm):round(top - 3 / pixelHeightMm)
                    near = max(1, r - localRows):min(plane.nRows, r + localRows);
                    if profile(r) < max(profile(near)) || profile(r) - b < minContrast * (p - b), continue; end
                    if any(profile(near) == profile(r) & near < r), continue; end   % one peak per flat top
                    layerHalf = b + (profile(r) - b) / 2;
                    [layerTop, layerBottom] = halfHeightEdges(profile, r, layerHalf, maxSteps);
                    if isnan(layerTop) || isnan(layerBottom), continue; end
                    layerEchoes(end+1, :) = [profile(r), layerBottom, (layerBottom - layerTop) * pixelHeightMm, b, p, pixelHeightMm, plane.nRows, numel(columnProfiles)]; %#ok<SAGROW>
                end
            end
        end
    end
end

%% SUMMARIZE

angleDeg = [rec.angleDeg].'; widthMm = [rec.widthMm].'; clipped = [rec.clipped].'; trailing = [rec.trailing].';
bone = string({rec.bone}).'; group = [rec.group].';
fprintf('Columns tried %d, measured %d, rejected %d (no clear echo or no half-height crossing within %g mm).\n', ...
    nTried, numel(rec), nRejected, maxHalfWidthMm);

% The effect of tilt: the width should grow with the angle.
fprintf('\nWidth by angle (all bones): bin | n | median | IQR (mm)\n');
for a = 1:numel(angleBinEdges) - 1
    sel = angleDeg >= angleBinEdges(a) & angleDeg < angleBinEdges(a + 1);
    if any(sel)
        fprintf(' %2d-%2d deg | %5d | %.2f | %.2f-%.2f\n', angleBinEdges(a), angleBinEdges(a + 1), sum(sel), ...
            median(widthMm(sel)), prctile(widthMm(sel), 25), prctile(widthMm(sel), 75));
    end
end

% The h estimate: points square to the beam, per group, per bone and overall.
square = angleDeg < squareAngleDeg;
fprintf('\nSquare to the beam (theta < %g deg): group | n | median width | IQR | clipped | trailing echo\n', squareAngleDeg);
for gName = unique(group(square)).'
    sel = square & group == gName;
    fprintf(' %-15s | %4d | %.2f | %.2f-%.2f | %3.0f%% | %3.0f%%\n', gName, sum(sel), median(widthMm(sel)), ...
        prctile(widthMm(sel), 25), prctile(widthMm(sel), 75), 100 * mean(clipped(sel)), 100 * mean(trailing(sel)));
end
for boneCode = unique(bone).'
    sel = square & bone == boneCode;
    fprintf(' bone %s          | %4d | %.2f | %.2f-%.2f | %3.0f%% | %3.0f%%\n', boneCode, sum(sel), median(widthMm(sel)), ...
        prctile(widthMm(sel), 25), prctile(widthMm(sel), 75), 100 * mean(clipped(sel)), 100 * mean(trailing(sel)));
end
hMm = median(widthMm(square));
fprintf(' all             | %4d | %.2f | %.2f-%.2f | %3.0f%% | %3.0f%%\n', sum(square), hMm, ...
    prctile(widthMm(square), 25), prctile(widthMm(square), 75), 100 * mean(clipped(square)), 100 * mean(trailing(square)));

% Clipped against unclipped echoes, to see how much saturation widens the measurement.
fprintf('\nSquare to the beam, clipped vs not: median %.2f mm (n = %d) vs %.2f mm (n = %d)\n', ...
    median(widthMm(square & clipped)), sum(square & clipped), median(widthMm(square & ~clipped)), sum(square & ~clipped));

% What the decided h means for the method.
fprintf('\nMeasured h = %.2f mm; decided h = %.2f mm -> sigma_d = h/sqrt(2 pi) = %.2f mm; tissue-level fraction h/L = %.3f (L = %.1f mm)\n', ...
    hMm, decidedHMm, decidedHMm / sqrt(2*pi), decidedHMm / windowMm, windowMm);

%% IS THE BONE ECHO THICKER THAN OTHER BRIGHT LINES?

% R tells thick from thin. That only helps if the bone echo is thicker than
% the other bright lines above it. Compare all measured bone echoes (any angle)
% with the bright lines found above them, overall and at matched brightness.
fprintf('\nHalf-height width: bone echoes %.2f mm (IQR %.2f-%.2f, n = %d), other bright lines above %.2f mm (IQR %.2f-%.2f, n = %d)\n', ...
    median(boneEchoes(:,3)), prctile(boneEchoes(:,3), 25), prctile(boneEchoes(:,3), 75), size(boneEchoes, 1), ...
    median(layerEchoes(:,3)), prctile(layerEchoes(:,3), 25), prctile(layerEchoes(:,3), 75), size(layerEchoes, 1));
fprintf('Peak brightness: bone median %.0f, other lines median %.0f; clipped (>= 250): bone %.0f%%, other lines %.0f%%\n', ...
    median(boneEchoes(:,1)), median(layerEchoes(:,1)), 100 * mean(boneEchoes(:,1) >= 250), 100 * mean(layerEchoes(:,1) >= 250));
for peakBand = [100 150; 150 200; 200 250; 250 256].'
    selB = boneEchoes(:,1) >= peakBand(1) & boneEchoes(:,1) < peakBand(2);
    selL = layerEchoes(:,1) >= peakBand(1) & layerEchoes(:,1) < peakBand(2);
    fprintf(' peak %3d-%3d: bone %.2f mm (n = %4d), other lines %.2f mm (n = %4d)\n', peakBand(1), peakBand(2), ...
        median(boneEchoes(selB,3)), sum(selB), median(layerEchoes(selL,3)), sum(selL));
end

%% WHAT THE NOTHING-BELOW SCORE GIVES WITH THIS h

% S = clip(1 - (mu - b) / (t - b)) with t = b + (p - b) h / L, mu = mean of the
% window from gap g to g + L below the bottom edge of the echo. Bone should
% get a high S, the other bright lines a low one.
for gapMm = [1 3]
    sBone  = nothingBelowScore(boneEchoes,  columnProfiles, decidedHMm, windowMm, gapMm);
    sLayer = nothingBelowScore(layerEchoes, columnProfiles, decidedHMm, windowMm, gapMm);
    fprintf('S with h = %.2f mm, g = %g mm: bone median %.2f (S > 0.5: %.0f%%), other lines median %.2f (S > 0.5: %.0f%%)\n', ...
        decidedHMm, gapMm, median(sBone, 'omitnan'), 100 * mean(sBone(~isnan(sBone)) > 0.5), ...
        median(sLayer, 'omitnan'), 100 * mean(sLayer(~isnan(sLayer)) > 0.5));
end

%% LOCAL FUNCTIONS

function [top, bottom] = halfHeightEdges(profile, peakRow, halfLevel, maxSteps)
% Walk up and down from the peak to where the brightness first drops below
% halfLevel, with linear interpolation between the last row above and the
% first row below. NaN when no crossing lies within maxSteps rows.
top = NaN; bottom = NaN;
for step = 1:maxSteps
    r = peakRow - step;
    if r < 1, break; end
    if profile(r) < halfLevel
        top = r + (halfLevel - profile(r)) / (profile(r + 1) - profile(r));
        break;
    end
end
for step = 1:maxSteps
    r = peakRow + step;
    if r > numel(profile), break; end
    if profile(r) < halfLevel
        bottom = r - (halfLevel - profile(r)) / (profile(r - 1) - profile(r));
        break;
    end
end
end

function S = nothingBelowScore(echoes, columnProfiles, hMm, windowMm, gapMm)
% Nothing-below score of each echo, measured from its bottom edge. A window
% cut by the image bottom to less than 3 mm gives NaN (S = 1 by the rule,
% left out here so it does not flatter either side).
S = nan(size(echoes, 1), 1);
for e = 1:size(echoes, 1)
    b = echoes(e, 4); p = echoes(e, 5); pixelHeightMm = echoes(e, 6); nRows = echoes(e, 7);
    profile = columnProfiles{echoes(e, 8)};
    firstRow = ceil(echoes(e, 2) + gapMm / pixelHeightMm);
    lastRow  = min(nRows, floor(echoes(e, 2) + (gapMm + windowMm) / pixelHeightMm));
    if (lastRow - firstRow + 1) * pixelHeightMm < 3, continue; end
    mu = mean(profile(firstRow:lastRow));
    t  = b + (p - b) * hMm / windowMm;
    S(e) = min(1, max(0, 1 - (mu - b) / (t - b)));
end
end
