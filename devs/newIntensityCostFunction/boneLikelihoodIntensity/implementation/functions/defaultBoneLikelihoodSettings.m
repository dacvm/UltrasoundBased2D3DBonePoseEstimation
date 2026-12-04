function settings = defaultBoneLikelihoodSettings()
%DEFAULTBONELIKELIHOODSETTINGS Starting settings of the intensityBoneLikelihood cost.
% Every demo and the dev setup start from the same settings, and change
% only the one they study. Keeping the decided and starting values in one
% place means a demo can never quietly use an outdated value. The values
% and the reasons behind them are recorded in ../../notes.md (sections
% Settings and Decided).
%
% The struct has the same flat layout as config.cost.parameters in a run
% (fixed parameters and one value of each hyperparameter side by side), so
% it can be placed there directly. In the move phase these values become
% the config templates, and this function is dropped.
%
% Output:
%   settings - Struct with fields
%     boneEchoThicknessMm - h: bone echo thickness along depth, measured on
%                           m05 (O5). Sets the depth Gaussian of the
%                           reflection score R, sigma_d = h / sqrt(2 pi).
%                           Fixed parameter.
%     echoPeakPercentile  - Percentile of an image's brightness taken as
%                           its echo peak level p. The background level b
%                           is the median. Fixed parameter.

settings.boneEchoThicknessMm = 0.4;
settings.echoPeakPercentile  = 99.9;
end
