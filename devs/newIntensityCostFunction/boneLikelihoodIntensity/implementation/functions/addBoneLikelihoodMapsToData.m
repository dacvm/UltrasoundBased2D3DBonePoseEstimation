function data = addBoneLikelihoodMapsToData(data, settings)
%ADDBONELIKELIHOODMAPSTODATA Do the preparation step of the new cost: store the reach maps in data.
% The intensityBoneLikelihood cost reads one map per image, B_hat. The map
% does not depend on the pose, so it is built once before the optimization
% and handed to the cost inside data, like the blurred images of
% intensityLine. In the framework this happens in
% prepareBonePoseOptimizationInputs; during development this function does
% the same step, so the demos and the dev cost see data exactly as they
% will after the move phase.
%
% Only B_hat is kept, in single precision (about 1.6 MB per m05 image);
% R, S and B are left out, because the cost never reads them and demos can
% recompute them with computeBoneLikelihoodMaps.
%
% Inputs:
%   data     - Prepared data from prepareBonePoseOptimizationInputs (or the
%              dev setup). Only data.imagePlanesRef is read.
%   settings - Map settings, for example config.cost.parameters: see
%              computeBoneLikelihoodMaps.
%
% Output:
%   data     - Copy of data with data.extra.intensityBoneLikelihood.maps:
%              a 1-by-nPlanes cell array, cell k holding B_hat of plane k
%              as single, [column, row] like the image.

maps = computeBoneLikelihoodMaps(data.imagePlanesRef, settings);
data.extra.intensityBoneLikelihood.maps = {maps.reachMap};
end
