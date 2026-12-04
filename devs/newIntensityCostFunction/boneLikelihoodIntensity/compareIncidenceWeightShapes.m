% COMPAREINCIDENCEWEIGHTSHAPES Compare incidence-weight shapes on cost slices around the marker pose (O3c).
% The incidence weight w = c^n decides how much each sample point counts.
% This script asks what the steepness does to the cost itself: for several
% weight shapes it moves the bone along each of the six optimizer axes
% around the marker-based pose and records
%   - the dip: how much lower the cost is at the bottom of the slice than
%     at its ends (deeper = the term changes more during a run);
%   - where the bottom lies (does the weight move the best pose?);
%   - the effective share of points that still count,
%     (sum w)^2 / (M * sum w^2), per plane at the marker pose.
% The map is a stand-in for the bone-likelihood map: the reflection score R
% (depth Gaussian with an assumed echo thickness h, rescaled b..p) with
% reach (2D Gaussian, rescaled by its maximum). The nothing-below score S is
% left out. The sampling follows cost_intensityLine (0.1 mm spacing, real
% 30 deg facing cut, interp2 on the map) with a weighted mean per plane.
% It uses the m05 export with the marker-based pose (no segmentation, no
% coarse registration).
% Result (2026-12-04, m05, 12 slices): dip relative to n = 0 is 1.09 / 1.18 /
% 1.27 / 1.37 / 1.46 for n = 6 / 14 / 24 / 40 / 60, and 1.28 for a smooth
% step at 18 deg. The bottom of each slice stays at the same offset for all
% shapes. Effective points (median / worst plane): 93% / 75% at n = 14,
% 87% / 57% at n = 24, 74% / 43% at n = 40. Takes about 5 minutes.
% See notes.md, "Steepness of the incidence weight (answer to O3c)".
% This script lives in devs/newIntensityCostFunction/boneLikelihoodIntensity/.

termFolder  = fileparts(mfilename('fullpath'));
projectRoot = fileparts(fileparts(fileparts(termFolder)));
addpath(genpath(fullfile(projectRoot, 'functions')));
s = load(fullfile(projectRoot, 'tools', 'ultrasoundSpatialProcessing', 'outputs', 'validSnapshots_20261130_124456.mat'), ...
    'validSnapshots', 'validBonePoses');

%% SETTINGS

cfg.intersection.normalFacingToleranceDeg = 30;   % the real, shared facing cut
cfg.logging.printEvaluationProgress = false;
spacingMm    = 0.1;     % sample spacing, as in cost_intensityLine
hMm          = 1.0;     % assumed echo thickness (O5 not measured yet)
reachSigmaMm = 1.5;     % reach blur width of the stand-in map
offsets      = -4:1:4;  % slice offsets: mm for shifts, deg for turns

% Weight shapes, all as functions of the incidence c. The smooth step is a
% logistic in the angle with its half point at 18 deg and a 2 deg width,
% to compare a cliff-shaped weight with the power of c.
shapes = { ...
    'n=0',    @(c) ones(size(c)); ...
    'n=6',    @(c) c.^6; ...
    'n=14',   @(c) c.^14; ...
    'n=24',   @(c) c.^24; ...
    'n=40',   @(c) c.^40; ...
    'n=60',   @(c) c.^60; ...
    'step18', @(c) 1 ./ (1 + exp((acosd(min(1, c)) - 18) / 2))};
nShapes = size(shapes, 1);

% Gaussian blur along one image dimension. Dividing by the blurred image of
% ones keeps the edges from darkening, as blurWithGaussian does.
gaussianKernel = @(sigmaPx) exp(-((-ceil(3*sigmaPx):ceil(3*sigmaPx)).^2) / (2*sigmaPx^2));
kernelAlong    = @(k, dim) reshape(k / sum(k), [numel(k) * (dim == 1) + (dim ~= 1), numel(k) * (dim == 2) + (dim ~= 2)]);
blurAlong      = @(A, k, dim) conv2(A, kernelAlong(k, dim), 'same') ./ conv2(ones(size(A)), kernelAlong(k, dim), 'same');

allDip = zeros(0, nShapes); allArgmin = zeros(0, nShapes); effectiveShare = zeros(0, nShapes);
for bonePose = s.validBonePoses.bonePoses
    T_CT_ref_marker = bonePose.data(1).T_CT_ref;
    groups = s.validSnapshots(strcmp({s.validSnapshots.bone}, bonePose.bone));
    planes = [];
    for g = groups
        for k = 1:numel(g.data)
            planes = [planes, g.data(k).plane]; %#ok<AGROW>
        end
    end
    nPlanes = numel(planes);

    %% BUILD THE STAND-IN MAP ONCE PER IMAGE

    maps = cell(1, nPlanes);
    for i = 1:nPlanes
        img = double(planes(i).image);   % stored [column, row]: depth runs along dimension 2
        pixelWidthMm  = planes(i).W / planes(i).nCols;
        pixelHeightMm = planes(i).H / planes(i).nRows;
        b = median(img(:));
        p = prctile(img(:), 99.9);
        % Reflection score: depth-only Gaussian with sigma_d = h / sqrt(2 pi), rescaled b..p.
        depthAverage = blurAlong(img, gaussianKernel(hMm / sqrt(2*pi) / pixelHeightMm), 2);
        R = min(1, max(0, (depthAverage - b) / (p - b)));
        % Reach: 2D Gaussian blur, then rescale by the image's own maximum.
        reached = blurAlong(blurAlong(R, gaussianKernel(reachSigmaMm / pixelWidthMm), 1), ...
            gaussianKernel(reachSigmaMm / pixelHeightMm), 2);
        maps{i} = reached / max(reached(:));
    end

    %% SLICE THE COST ALONG EACH OPTIMIZER AXIS

    % Rotate about the mesh centre at the marker pose, like data.pivotPointRef.
    pivotPointRef = mean(applyRigidTransform(bonePose.meshCT.Points, T_CT_ref_marker), 1).';
    for axis = 1:6
        costs = zeros(numel(offsets), nShapes);
        for o = 1:numel(offsets)
            poseVector = zeros(6, 1);
            if axis <= 3
                poseVector(axis) = offsets(o);
            else
                poseVector(axis) = deg2rad(offsets(o));
            end
            T_CT_ref_candidate = stateVectorToTMatrix(poseVector, T_CT_ref_marker, pivotPointRef);
            poseEvaluation = computeProbeFacingPixelsForPose(bonePose.meshCT, planes, T_CT_ref_candidate, cfg);

            % Plane evidence for every shape; a plane with no visible bone keeps 0.
            evidence = zeros(nPlanes, nShapes);
            for i = 1:nPlanes
                c = poseEvaluation(i).segmentFacingScore(poseEvaluation(i).probeFacingSegmentMask);
                segmentsUV = poseEvaluation(i).probeFacingSegmentsUV;
                sampleUV = zeros(0, 2);
                sampleC  = zeros(0, 1);
                for q = 1:numel(segmentsUV)
                    nPoints   = max(2, ceil(norm(segmentsUV{q}(2,:) - segmentsUV{q}(1,:)) / spacingMm) + 1);
                    fractions = linspace(0, 1, nPoints).';
                    sampleUV  = [sampleUV; segmentsUV{q}(1,:) + fractions .* (segmentsUV{q}(2,:) - segmentsUV{q}(1,:))]; %#ok<AGROW>
                    sampleC   = [sampleC; repmat(c(q), nPoints, 1)];                                                     %#ok<AGROW>
                end
                if isempty(sampleUV), continue; end
                pixelWidthMm  = planes(i).W / planes(i).nCols;
                pixelHeightMm = planes(i).H / planes(i).nRows;
                columnPosition = min(max(sampleUV(:,1) / pixelWidthMm  + 0.5, 1), planes(i).nCols);
                rowPosition    = min(max(sampleUV(:,2) / pixelHeightMm + 0.5, 1), planes(i).nRows);
                mapValue = interp2(maps{i}, rowPosition, columnPosition, 'linear');

                shareRow = zeros(1, nShapes);
                for sIdx = 1:nShapes
                    w = shapes{sIdx, 2}(sampleC);
                    evidence(i, sIdx) = sum(w .* mapValue) / sum(w);
                    shareRow(sIdx) = sum(w)^2 / (numel(w) * sum(w.^2));
                end
                % Record the effective share once per plane, at the marker pose.
                if axis == 1 && offsets(o) == 0
                    effectiveShare(end+1, :) = shareRow; %#ok<SAGROW>
                end
            end
            costs(o, :) = 1 - mean(evidence, 1);
        end

        % Dip = mean cost at the two slice ends minus the lowest cost.
        [lowest, lowestIndex] = min(costs, [], 1);
        ends = mean(costs([1 end], :), 1);
        allDip(end+1, :)    = ends - lowest;          %#ok<SAGROW>
        allArgmin(end+1, :) = offsets(lowestIndex);   %#ok<SAGROW>
        fprintf('%s axis %d: ', bonePose.bone, axis);
        for sIdx = 1:nShapes
            fprintf('%s dip %.3f at %+d | ', shapes{sIdx, 1}, ends(sIdx) - lowest(sIdx), offsets(lowestIndex(sIdx)));
        end
        fprintf('\n');
    end
end

%% SUMMARY OVER ALL SLICES

fprintf('\nShape  | median dip | dip vs n=0 | mean |offset of bottom| | effective points median / worst\n');
for sIdx = 1:nShapes
    fprintf('%-6s | %10.3f | %10.2f | %25.2f | %6.2f / %.2f\n', shapes{sIdx, 1}, median(allDip(:, sIdx)), ...
        median(allDip(:, sIdx) ./ allDip(:, 1)), mean(abs(allArgmin(:, sIdx))), ...
        median(effectiveShare(:, sIdx)), min(effectiveShare(:, sIdx)));
end
