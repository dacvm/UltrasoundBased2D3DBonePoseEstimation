% CHECKGRAZINGONLYPLANES Check how often a plane sees the bone only at grazing angles (O3b).
% The incidence-weighted mean of each plane divides by the sum of its
% weights, so a plane whose points are all tilted still gets full say in
% the cost. This script counts such planes on real data and compares the
% per-plane evidence of two ways to summarize a plane:
%   option 1 (kept):     E = sum(w .* e) / sum(w)
%   option 3 (rejected): E = sum(w .* e) / M     (M = number of points)
% It uses the marker-based bone pose from the spatial-processing export
% (no segmentation, no coarse registration) and the real 30 deg facing cut.
% The echo e at each point is a stand-in for the bone-likelihood map: the
% brightest pixel within +-3 mm along the image column, rescaled from the
% image median (b) to its 99.9th percentile (p).
% Result (2026-12-04, m05, n = 14): 1 of 25 planes has no point under
% 15 deg, and it holds only 7 points. Rank correlation of the plane
% evidence with the plane's mean weight: 0.48 (option 1), 0.82 (option 3).
% See notes.md, "Planes with only grazing points (answer to O3b)".
% This script lives in devs/newIntensityCostFunction/boneLikelihoodIntensity/.

termFolder  = fileparts(mfilename('fullpath'));
projectRoot = fileparts(fileparts(fileparts(termFolder)));
addpath(genpath(fullfile(projectRoot, 'functions')));
s = load(fullfile(projectRoot, 'tools', 'ultrasoundSpatialProcessing', 'outputs', 'validSnapshots_20261130_124456.mat'), ...
    'validSnapshots', 'validBonePoses');

%% SETTINGS

% Use the facing cut the optimization uses, so the kept points are the
% ones the cost would read.
cfg.intersection.normalFacingToleranceDeg = 30;
cfg.logging.printEvaluationProgress = false;
spacingMm = 0.1;   % same sample spacing as cost_intensityLine
searchMm  = 3;     % depth window that absorbs the 0.6-1.6 mm echo offset
n         = 14;    % steep incidence weight exponent (O3c candidate)

%% SUMMARIZE EVERY PLANE AT THE MARKER-BASED POSE

fprintf('%-16s %2s | %5s | %6s | %6s | %6s | %6s | %6s\n', ...
    'group', '#', 'M', 'f<15', 'wbar', 'plain', 'opt 1', 'opt 3');
planeSummary = zeros(0, 5);   % [fraction under 15 deg, mean weight, plain mean, option 1, option 3]
for bonePose = s.validBonePoses.bonePoses
    T_CT_ref = bonePose.data(1).T_CT_ref;
    groups   = s.validSnapshots(strcmp({s.validSnapshots.bone}, bonePose.bone));
    for g = groups
        for k = 1:numel(g.data)
            plane = g.data(k).plane;
            img = double(plane.image);   % stored [column, row]
            b = median(img(:));
            p = prctile(img(:), 99.9);
            pixelWidthMm  = plane.W / plane.nCols;
            pixelHeightMm = plane.H / plane.nRows;

            % Predicted probe-facing bone line and the incidence c of each segment.
            ev = computeProbeFacingPixelsForPose(bonePose.meshCT, plane, T_CT_ref, cfg);
            c  = ev.segmentFacingScore(ev.probeFacingSegmentMask);
            segmentsUV = ev.probeFacingSegmentsUV;

            % Evenly spaced points along every kept segment; each point takes its segment's c.
            sampleUV = zeros(0, 2);
            sampleC  = zeros(0, 1);
            for q = 1:numel(segmentsUV)
                nPoints   = max(2, ceil(norm(segmentsUV{q}(2,:) - segmentsUV{q}(1,:)) / spacingMm) + 1);
                fractions = linspace(0, 1, nPoints).';
                sampleUV  = [sampleUV; segmentsUV{q}(1,:) + fractions .* (segmentsUV{q}(2,:) - segmentsUV{q}(1,:))]; %#ok<AGROW>
                sampleC   = [sampleC; repmat(c(q), nPoints, 1)];                                                     %#ok<AGROW>
            end
            M = size(sampleUV, 1);
            if M == 0
                fprintf('%-16s %2d | %5d | (no visible bone)\n', g.name, k, 0);
                continue;
            end

            % Echo stand-in per point: brightest pixel in the depth window, rescaled b..p.
            column = min(max(round(sampleUV(:,1) / pixelWidthMm + 0.5), 1), plane.nCols);
            row    = sampleUV(:,2) / pixelHeightMm + 0.5;
            halfRows = round(searchMm / pixelHeightMm);
            echo = zeros(M, 1);
            for m = 1:M
                rows = max(1, round(row(m)) - halfRows):min(plane.nRows, round(row(m)) + halfRows);
                echo(m) = min(1, max(0, (max(img(column(m), rows)) - b) / (p - b)));
            end

            % The three ways to summarize this plane.
            angleDeg = acosd(min(1, sampleC));
            w = sampleC .^ n;
            plainMean = mean(echo);
            option1   = sum(w .* echo) / sum(w);
            option3   = sum(w .* echo) / M;
            fprintf('%-16s %2d | %5d | %6.2f | %6.2f | %6.2f | %6.2f | %6.2f\n', ...
                g.name, k, M, mean(angleDeg < 15), mean(w), plainMean, option1, option3);
            planeSummary(end+1, :) = [mean(angleDeg < 15), mean(w), plainMean, option1, option3]; %#ok<SAGROW>
        end
    end
end

%% HOW OFTEN DOES THE PROBLEM OCCUR, AND WHAT DRIVES EACH OPTION?

% A plane is "grazing-only" when none of its points faces the probe within 15 deg.
fprintf('\nPlanes: %d. With no point under 15 deg: %d.\n', size(planeSummary, 1), sum(planeSummary(:,1) == 0));

% If a plane's evidence follows its mean weight closely, the summary is
% driven by geometry (how squarely the bone faces the probe) more than by
% the image.
fprintf('Rank correlation with the mean weight: plain %.2f, option 1 %.2f, option 3 %.2f\n', ...
    corr(planeSummary(:,2), planeSummary(:,3), 'Type', 'Spearman'), ...
    corr(planeSummary(:,2), planeSummary(:,4), 'Type', 'Spearman'), ...
    corr(planeSummary(:,2), planeSummary(:,5), 'Type', 'Spearman'));
