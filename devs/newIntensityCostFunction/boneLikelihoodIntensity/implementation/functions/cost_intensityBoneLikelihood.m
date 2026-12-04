function [cost, details] = cost_intensityBoneLikelihood(poseVector, data, config)
%COST_INTENSITYBONELIKELIHOOD Score how much the image looks like bone where the bone should be.
% For one candidate pose, this cost cuts the CT bone mesh with every
% ultrasound image plane and keeps the parts of the cut that face the
% probe: the predicted bone line, where ultrasound should show the bone
% surface. It then reads the bone-likelihood map B_hat along that line. The
% more the image looks like a bone surface under the predicted lines, the
% lower (better) the cost.
%
% It follows cost_intensityLine step by step (same geometry, same sample
% points, same reading of the image), with two differences:
%   1. It reads a different map. intensityLine reads the image blurred by a
%      Gaussian, divided by 255; the blur that gives it reach also flattens
%      the echo, so its peak uses only a small part of the 0-1 range. This
%      cost reads B_hat, built once per image by computeBoneLikelihoodMaps:
%      bright (R) and nothing below (S), blurred for reach and rescaled so
%      the bone peak is 1 in every image.
%   2. It weights the sample points by incidence. A bone surface tilted
%      away from the beam sends its echo away from the probe, so it looks
%      dim even at the correct pose (on m05 the echo starts to fade at about
%      15 degrees and is half gone at 17-19 degrees). Reading those parts as
%      strongly as the square-on parts would blur the evidence; each point
%      therefore gets the weight w = c^n, where c is the cosine between the
%      surface normal of its mesh face and the direction back to the probe.
% It uses the image intensity only: no segmentation and nothing derived
% from it.
%
% Cost:
%   For plane i, evidence_i is the weighted mean of B_hat over its sample
%   points m (every sampleSpacingMm along the probe-facing segments):
%
%       evidence_i = sum_m w_im B_hat_i(s_im) / sum_m w_im,   w_im = c_im^n
%
%   Dividing by the sum of the weights keeps a plane's evidence in [0, 1]
%   whatever its geometry, so a plane seen at a slant is not punished for
%   its slant. With n = 0 every weight is 1 and evidence_i is the plain
%   mean. A plane where the probe-facing bone does not cross the image has
%   no sample points and gets evidence_i = 0: the pose explains nothing in
%   that image. Every plane counts equally, so
%
%       cost = 1 - mean over all planes of evidence_i
%
%   The cost lies in [0, 1]: 0 would mean every predicted line lies on the
%   bone peak of its map, 1 means no evidence at all.
%
% Inputs:
%   poseVector - Six-value perturbation around data.T_CT_ref_initial,
%                rotating about data.pivotPointRef.
%   data       - Prepared data. It must contain
%                data.extra.intensityBoneLikelihood.maps, one B_hat per
%                plane (addBoneLikelihoodMapsToData during development).
%   config     - Scalar runtime configuration with
%                intersection.normalFacingToleranceDeg, logging, and
%                cost.parameters.sampleSpacingMm and
%                cost.parameters.incidenceWeightExponent (n).
%
% Outputs:
%   cost       - Scalar in [0, 1]; lower is better.
%   details    - Candidate geometry, per-plane evidence, and per plane the
%                sample points with their incidence and map values, the mean
%                evidence, and the settings used.

%% BUILD THE CANDIDATE POSE

% Convert the optimizer state into the transform that places the CT mesh in ref.
T_CT_ref_candidate   = stateVectorToTMatrix(poseVector, data.T_CT_ref_initial, data.pivotPointRef);
T_bone_ref_candidate = T_CT_ref_candidate * data.T_bone_CT;

%% FIND WHERE THE BONE SHOULD APPEAR IN EVERY IMAGE

% Cut the mesh with every image plane and keep only the probe-facing parts,
% as straight segments in plane coordinates (mm), clipped to the image. The
% facing score of every segment is the incidence c used for the weights.
[poseEvaluation, boneMeshRefCandidate] = computeProbeFacingPixelsForPose( ...
    data.boneMeshCT, data.imagePlanesRef, T_CT_ref_candidate, config);

%% READ THE BONE-LIKELIHOOD MAP ALONG THE PREDICTED BONE LINES

costParameters = config.cost.parameters;
reachMaps      = data.extra.intensityBoneLikelihood.maps;
nPlanes        = numel(data.imagePlanesRef);

% A plane that keeps the initial zero has no visible bone at this pose.
perPlaneEvidence        = zeros(1, nPlanes);
perPlaneSampleCount     = zeros(1, nPlanes);
perPlaneSampleUV        = cell(1, nPlanes);
perPlaneSampleIncidence = cell(1, nPlanes);
perPlaneSampleMapValue  = cell(1, nPlanes);

for planeIndex = 1:nPlanes
    plane = data.imagePlanesRef(planeIndex);

    % Evenly spaced points along the predicted line, as [u v] in mm, each
    % with the incidence c of the mesh face it lies on. A long segment gets
    % more points, so it counts more in this plane's mean.
    [sampleUV, sampleIncidence] = sampleProbeFacingSegments(poseEvaluation(planeIndex), costParameters.sampleSpacingMm);
    perPlaneSampleUV{planeIndex}        = sampleUV;
    perPlaneSampleIncidence{planeIndex} = sampleIncidence;
    perPlaneSampleCount(planeIndex)     = size(sampleUV, 1);

    % No sample points means no visible bone: keep this plane's evidence at 0.
    if isempty(sampleUV)
        continue;
    end

    % Pixel k covers [(k-1), k] pixel sizes, so its centre is at
    % (k - 0.5) pixel sizes; a position in mm therefore lies at
    % mm / pixel size + 0.5 in continuous pixel units. A point exactly on
    % the outer image edge lies half a pixel beyond the last centre, where
    % interp2 has no value, so it is moved onto that centre.
    pixelWidthMm   = plane.W / plane.nCols;
    pixelHeightMm  = plane.H / plane.nRows;
    columnPosition = min(max(sampleUV(:, 1) / pixelWidthMm  + 0.5, 1), plane.nCols);
    rowPosition    = min(max(sampleUV(:, 2) / pixelHeightMm + 0.5, 1), plane.nRows);

    % Linear interpolation keeps the read value, and so the cost, smooth
    % when a point moves by less than a pixel. interp2(V, x, y) takes x
    % along the SECOND dimension of V; the maps are [column, row], so x is
    % the row position. The map is single; the evidence is kept in double.
    mapValues = double(interp2(reachMaps{planeIndex}, rowPosition, columnPosition, 'linear'));
    perPlaneSampleMapValue{planeIndex} = mapValues;

    % Square-on points count fully and tilted ones less: c^n falls from 1
    % at c = 1 toward 0 as the surface tilts away. Dividing by the sum of
    % the weights makes it a weighted mean, still in [0, 1].
    sampleWeights = sampleIncidence .^ costParameters.incidenceWeightExponent;
    perPlaneEvidence(planeIndex) = sum(sampleWeights .* mapValues) / sum(sampleWeights);
end

%% TURN THE EVIDENCE INTO A COST

% Every plane is weighted the same, whatever the length of its bone line,
% so a few planes with long lines cannot outvote the others.
meanEvidence = mean(perPlaneEvidence);
cost         = 1 - meanEvidence;

%% PACKAGE DETAILS FOR INSPECTION

% Keep the common geometry at the top level, where evaluation code expects it.
details.T_CT_ref_candidate   = T_CT_ref_candidate;
details.T_bone_ref_candidate = T_bone_ref_candidate;
details.boneMeshRefCandidate = boneMeshRefCandidate;
details.poseEvaluation       = poseEvaluation;

details.perPlaneEvidence        = perPlaneEvidence;          % Weighted mean B_hat along the line per plane, in [0, 1].
details.perPlaneSampleCount     = perPlaneSampleCount;       % Number of sample points per plane; 0 means no visible bone.
details.perPlaneSampleUV        = perPlaneSampleUV;          % [u v] sample points in mm per plane.
details.perPlaneSampleIncidence = perPlaneSampleIncidence;   % Incidence c of every sample point; its weight is c^n.
details.perPlaneSampleMapValue  = perPlaneSampleMapValue;    % B_hat read at every sample point.
details.meanEvidence            = meanEvidence;              % Mean of perPlaneEvidence; cost = 1 - meanEvidence.
details.costSettings            = costParameters;
details.status                  = 'bone_likelihood_cost_computed';
end
