function [sampleUV, sampleIncidence] = sampleProbeFacingSegments(planeEvaluation, sampleSpacingMm)
%SAMPLEPROBEFACINGSEGMENTS Place evenly spaced points on one plane's predicted bone line.
% The cost reads the bone-likelihood map at points along the predicted bone
% line, the probe-facing part of the cut between the bone mesh and the image
% plane. This function places those points, exactly as cost_intensityLine
% does: every segment of the line gets points no more than sampleSpacingMm
% apart, and at least its two endpoints, so a long segment gets more points
% than a short one.
%
% Each point also carries the incidence c of the mesh face its segment came
% from: the cosine of the angle between that face's outward normal and the
% direction back to the probe (1 = the beam hits the surface square on).
% The cost turns c into a weight, because a tilted bone surface sends its
% echo away from the probe and looks dim even at the correct pose. Keeping
% the incidence next to each point here means the weight can never be
% attached to the wrong point later.
%
% Inputs:
%   planeEvaluation - One element of the poseEvaluation struct array from
%                     computeProbeFacingPixelsForPose. Uses
%                     probeFacingSegmentsUV (cell of 2-by-2 [u v] segments in
%                     mm, row 1 = start, row 2 = end), segmentFacingScore
%                     (incidence of every cut segment) and
%                     probeFacingSegmentMask (which cut segments were kept).
%   sampleSpacingMm - Largest distance between neighbouring points, in mm.
%
% Outputs:
%   sampleUV        - M-by-2 [u v] sample points in mm (u along the image
%                     width, v along depth). Empty when no bone is visible.
%   sampleIncidence - M-by-1 incidence c of each sample point, in
%                     [cos(normalFacingToleranceDeg), 1].

segmentsUV = planeEvaluation.probeFacingSegmentsUV;

% segmentFacingScore holds a value for every cut segment, kept or not. The
% mask picks the kept ones in the same order as probeFacingSegmentsUV, so
% segmentIncidence(k) belongs to segmentsUV{k}.
segmentIncidence = planeEvaluation.segmentFacingScore(planeEvaluation.probeFacingSegmentMask);

% The points are collected segment by segment. Both lists start empty, so
% a plane without visible bone simply returns no points.
sampleUV        = zeros(0, 2);
sampleIncidence = zeros(0, 1);

for segmentIndex = 1:numel(segmentsUV)
    startUV = segmentsUV{segmentIndex}(1, :);
    endUV   = segmentsUV{segmentIndex}(2, :);

    % Dividing the length by the spacing gives the number of gaps, and one
    % more than that the number of points (0.35 mm at 0.1 mm spacing gives
    % 4 gaps and 5 points). A very short segment still keeps both endpoints.
    segmentLengthMm = norm(endUV - startUV);
    nPoints         = max(2, ceil(segmentLengthMm / sampleSpacingMm) + 1);

    % Evenly spaced fractions from 0 (start) to 1 (end) turn into points by
    % walking that fraction of the way from start to end.
    fractions = linspace(0, 1, nPoints).';
    sampleUV  = [sampleUV; startUV + fractions .* (endUV - startUV)]; %#ok<AGROW>

    % Every point on this segment lies on the same flat mesh face, so they
    % all share the segment's incidence.
    sampleIncidence = [sampleIncidence; repmat(segmentIncidence(segmentIndex), nPoints, 1)]; %#ok<AGROW>
end
end
