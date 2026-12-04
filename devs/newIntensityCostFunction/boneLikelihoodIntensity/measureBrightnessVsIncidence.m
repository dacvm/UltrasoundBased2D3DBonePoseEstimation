% MEASUREBRIGHTNESSVSINCIDENCE Measure how bright the bone echo is against the incidence c (O3a, O3c).
% Uses the marker-based bone pose from the spatial-processing export (no
% segmentation, no coarse registration). For every predicted surface point
% that faces the probe (tolerance 89 deg, so the fade beyond 30 deg shows),
% read the brightest pixel within +-3 mm along the image column (the echo
% sits 0.6-1.6 mm shallower than predicted), subtract the image background,
% and bin by the angle between surface normal and beam.
% Result (2026-12-04, m05): echo half-fades at ~17 deg (femur) and ~19 deg
% (tibia), i.e. n ~ 16 and ~ 12. See notes.md, "Brightness against incidence".
% This script lives in devs/newIntensityCostFunction/boneLikelihoodIntensity/.
termFolder   = fileparts(mfilename('fullpath'));
projectRoot  = fileparts(fileparts(fileparts(termFolder)));
figureFolder = fullfile(termFolder, 'figures');
addpath(genpath(fullfile(projectRoot, 'functions')));
s = load(fullfile(projectRoot, 'tools', 'ultrasoundSpatialProcessing', 'outputs', 'validSnapshots_20261130_124456.mat'), ...
    'validSnapshots', 'validBonePoses');

cfg.intersection.normalFacingToleranceDeg = 89;
cfg.logging.printEvaluationProgress = false;
searchMm   = 3;      % depth search half-width around the predicted point
spacingMm  = 0.2;    % sample spacing along the predicted line
binEdges   = 0:5:60; % angle bins in degrees
results    = struct();

for bonePose = s.validBonePoses.bonePoses
    boneCode = bonePose.bone;
    T_CT_ref = bonePose.data(1).T_CT_ref;
    groups   = s.validSnapshots(strcmp({s.validSnapshots.bone}, boneCode));
    angleDeg = []; echoAboveBg = []; groupOf = strings(0, 1);
    for g = groups
        for k = 1:numel(g.data)
            plane = g.data(k).plane;
            img   = double(plane.image);              % [column, row]
            bg    = median(img(:));
            pw = plane.W / plane.nCols;  ph = plane.H / plane.nRows;
            ev = computeProbeFacingPixelsForPose(bonePose.meshCT, plane, T_CT_ref, cfg);
            c  = ev.segmentFacingScore(ev.probeFacingSegmentMask);
            seg = ev.probeFacingSegmentsUV;
            % Sample points along every kept segment, each with its segment's c.
            uv = zeros(0, 2); cp = zeros(0, 1);
            for q = 1:numel(seg)
                n = max(2, ceil(norm(seg{q}(2,:) - seg{q}(1,:)) / spacingMm) + 1);
                f = linspace(0, 1, n).';
                uv = [uv; seg{q}(1,:) + f .* (seg{q}(2,:) - seg{q}(1,:))]; %#ok<AGROW>
                cp = [cp; repmat(c(q), n, 1)];                            %#ok<AGROW>
            end
            if isempty(uv), continue; end
            col = round(uv(:,1) / pw + 0.5);  row = uv(:,2) / ph + 0.5;
            % Keep only the shallowest predicted surface in each column: deeper
            % surfaces lie behind the bone and the beam never reaches them.
            keep = true(size(col));
            for cc = unique(col).'
                idx = find(col == cc);
                keep(idx) = row(idx) <= min(row(idx)) + 2 / ph;
            end
            half = round(searchMm / ph);
            for m = find(keep).'
                if col(m) < 1 || col(m) > plane.nCols, continue; end
                r0 = round(row(m));
                rows = max(1, r0 - half):min(plane.nRows, r0 + half);
                if numel(rows) < 2 * half + 1, continue; end   % window cut by the image edge
                angleDeg(end+1, 1)    = acosd(min(1, cp(m)));  %#ok<SAGROW>
                echoAboveBg(end+1, 1) = max(img(col(m), rows)) - bg; %#ok<SAGROW>
                groupOf(end+1, 1)     = string(g.name);        %#ok<SAGROW>
            end
        end
    end
    % Median echo per angle bin, relative to the 0-5 deg bin.
    nb = numel(binEdges) - 1; med = nan(nb, 1); cnt = zeros(nb, 1);
    for b = 1:nb
        inBin = angleDeg >= binEdges(b) & angleDeg < binEdges(b+1);
        cnt(b) = sum(inBin);
        if cnt(b) >= 20, med(b) = median(echoAboveBg(inBin)); end
    end
    rel = med / med(1);
    fprintf('\nBone %s: %d points, background-corrected echo (max within +-%g mm)\n', boneCode, numel(angleDeg), searchMm);
    fprintf(' angle bin | points | median echo | relative to 0-5 deg | cos(mid)\n');
    for b = 1:nb
        fprintf(' %2d-%2d deg | %6d | %11.1f | %19.2f | %.3f\n', binEdges(b), binEdges(b+1), cnt(b), med(b), rel(b), cosd(mean(binEdges(b:b+1))));
    end
    % Angle where the echo has fallen to half, by linear interpolation of the binned medians.
    mid = (binEdges(1:end-1) + binEdges(2:end)).' / 2;
    ok = ~isnan(rel);
    iHalf = find(rel(ok) < 0.5, 1);
    if isempty(iHalf)
        fprintf(' Echo stays above half up to %g deg.\n', max(mid(ok)));
    else
        r = rel(ok); a = mid(ok);
        thetaHalf = interp1(r(iHalf-1:iHalf), a(iHalf-1:iHalf), 0.5);
        fprintf(' Half-fade angle ~ %.1f deg -> n = ln0.5/ln(cos) ~ %.1f\n', thetaHalf, log(0.5) / log(cosd(thetaHalf)));
    end
    % Same per group, to see whether the curve is consistent across sites.
    for gName = unique(groupOf).'
        sel = groupOf == gName; medG = nan(nb, 1);
        for b = 1:nb
            inBin = sel & angleDeg >= binEdges(b) & angleDeg < binEdges(b+1);
            if sum(inBin) >= 20, medG(b) = median(echoAboveBg(inBin)); end
        end
        fprintf(' %-15s rel: %s\n', gName, sprintf('%5.2f ', medG / medG(1)));
    end
    results.(boneCode) = struct('angleDeg', angleDeg, 'echo', echoAboveBg, 'group', groupOf, 'binMedian', med, 'count', cnt);
end

% One figure: scatter and binned medians per bone.
fig = figure('Visible', 'off', 'Position', [0 0 1200 450]);
tiledlayout(1, 2);
for boneCode = string(fieldnames(results)).'
    R = results.(boneCode); nexttile; hold on;
    scatter(R.angleDeg, R.echo, 4, [0.6 0.6 0.6], 'filled', 'MarkerFaceAlpha', 0.3);
    plot((binEdges(1:end-1) + binEdges(2:end)) / 2, R.binMedian, 'k-o', 'LineWidth', 1.5);
    xline(30, 'r:', '30 deg cut'); xlabel('angle between surface normal and beam (deg)');
    ylabel('max brightness within \pm3 mm minus background'); title("Bone " + boneCode); grid on; xlim([0 60]);
end
exportgraphics(fig, fullfile(figureFolder, 'brightnessVsIncidence_m05.png'), 'Resolution', 100);
