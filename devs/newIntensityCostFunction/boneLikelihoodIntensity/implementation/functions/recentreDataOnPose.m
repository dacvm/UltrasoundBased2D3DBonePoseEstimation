function data = recentreDataOnPose(data, T_CT_ref_centre)
%RECENTREDATAONPOSE Make pose vector zero mean a chosen pose instead of the start pose.
% Every cost model reads the 6-value pose vector as a small correction
% around data.T_CT_ref_initial, turning about data.pivotPointRef. To look at
% the cost around another pose, for example the marker-based pose, the
% demos move that centre: the returned data treats T_CT_ref_centre as pose
% zero and turns about the mesh centre at that pose, just as preparation
% does for the coarse start pose.
%
% This is only for inspecting a cost (slices around a known pose). The cost
% functions do not compare a candidate with the start pose, so moving the
% centre does not change the cost of any pose in ref; it only changes how
% the pose vector is read.
%
% Inputs:
%   data            - Prepared data from prepareBonePoseOptimizationInputs.
%   T_CT_ref_centre - 4-by-4 transform from CT to ref that becomes pose zero.
%
% Output:
%   data            - Copy of data with T_CT_ref_initial,
%                     T_bone_ref_initial and pivotPointRef set for the new
%                     centre. Everything else is unchanged.

% Pose zero now means the new centre, and the anatomical-frame copy is
% derived from it so the two can never disagree.
data.T_CT_ref_initial   = T_CT_ref_centre;
data.T_bone_ref_initial = T_CT_ref_centre * data.T_bone_CT;

% Rotations turn about the mesh centre at the new pose, so a small rotation
% stays a small motion at the bone, as at the original start pose.
data.pivotPointRef = mean(applyRigidTransform(data.boneMeshCT.Points, T_CT_ref_centre), 1).';
end
