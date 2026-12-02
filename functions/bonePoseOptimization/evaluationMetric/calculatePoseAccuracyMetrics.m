function poseMetrics = calculatePoseAccuracyMetrics(poseVector, data, validationData)
%CALCULATEPOSEACCURACYMETRICS Measure one candidate pose against the ground truth and the data.
% This function computes the four numbers used to judge one bone pose:
% three errors against the ground-truth pose and the registration residual
% against the measured ultrasound points.
%
% Why it is needed:
%   A single optimization run is judged at several poses (the start pose,
%   the best pose, and the best pose of every CMA-ES generation). Computing
%   all four numbers in one place makes sure every pose is measured in
%   exactly the same way.
%
%   The two kinds of numbers answer different questions:
%     - The ground-truth errors say how close the pose is to the true pose.
%       They are only meaningful if the ground truth itself is accurate.
%     - The residual says how well the mesh fits the measured points. It
%       needs no ground truth, but a small residual does not prove the pose
%       is right.
%
% Inputs:
%   poseVector     - 6-by-1 pose correction [vx; vy; vz; wx; wy; wz] around
%                    data.T_CT_ref_initial (mm and radians, about the pivot).
%   data           - Prepared optimization data from
%                    prepareBonePoseOptimizationInputs.
%   validationData - Ground-truth data from prepareBonePoseOptimizationInputs.
%
% Output:
%   poseMetrics    - Struct with the fields:
%                    surfaceRmseMm              - RMS distance between matching
%                                                 mesh vertices of the candidate
%                                                 and the ground-truth bone (mm).
%                    translationErrorMm         - Distance between the bone-frame
%                                                 origins (mm).
%                    rotationErrorDeg           - Angle of the rotation between
%                                                 the two bone frames (degrees).
%                    registrationResidualRmseMm - RMS distance from the measured
%                                                 ultrasound points to the mesh (mm).

% Turn the pose correction into the CT-to-ref and bone-to-ref transforms,
% the same way the optimizer does.
T_CT_ref_candidate   = stateVectorToTMatrix(poseVector, data.T_CT_ref_initial, data.pivotPointRef);
T_bone_ref_candidate = T_CT_ref_candidate * data.T_bone_CT;

% Move the CT mesh to the candidate pose. The connectivity stays the same,
% so vertex k still matches vertex k of the ground-truth mesh.
candidatePointsRef = applyRigidTransform(data.boneMeshCT.Points, T_CT_ref_candidate);
candidateMeshRef   = triangulation(data.boneMeshCT.ConnectivityList, candidatePointsRef);

% Compare with the ground truth (valid only if the ground truth is accurate).
groundTruthBonePose = validationData.groundTruthBonePose;
poseMetrics.surfaceRmseMm      = calculateSurfaceRmseMm(groundTruthBonePose.boneMeshRef, candidateMeshRef);
poseMetrics.translationErrorMm = calculateTranslationErrorMm(groundTruthBonePose.T_bone_ref, T_bone_ref_candidate);
poseMetrics.rotationErrorDeg   = calculateRotationErrorDeg(groundTruthBonePose.T_bone_ref, T_bone_ref_candidate);

% Compare with the measured ultrasound points (no ground truth needed).
poseMetrics.registrationResidualRmseMm = calculateRegistrationResidualRmseMm(poseVector, data);
end
