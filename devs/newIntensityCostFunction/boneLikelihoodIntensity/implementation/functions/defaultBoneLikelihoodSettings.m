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
%     belowGapMm          - g: gap between a pixel and the start of the
%                           window below it, in mm. Just larger than the
%                           bone band plus its trailing echoes; 3 mm on m05.
%                           Hyperparameter (starting value).
%     belowWindowMm       - L: length of the window below the gap, in mm.
%                           Hyperparameter (starting value 6 mm, rounded).
%     belowWindowMinMm    - L_min: a window cut by the image bottom to less
%                           than this length (mm) is too short to judge, and
%                           the pixel gets S = 1. Fixed parameter.
%     reachSigmaMm        - sigma_r: width of the 2D Gaussian blur that gives
%                           the sharp map B its reach (mm); 0 = no reach
%                           step. Hyperparameter, swept over 1.5, 3, 5 mm;
%                           starting value 1.5 mm, which gave the deepest
%                           valleys on m05 (demo3_reach).
%     sampleSpacingMm     - Distance between sample points along the
%                           predicted bone line (mm), as in intensityLine.
%                           Fixed parameter.
%     incidenceWeightExponent - n: each sample point is weighted by c^n,
%                           where c is the incidence of its mesh face; 0 =
%                           plain mean. Hyperparameter, swept over 0, 14,
%                           24; default 14 (O3c).

% Reflection score R.
settings.boneEchoThicknessMm = 0.4;
settings.echoPeakPercentile  = 99.9;

% Nothing-below score S.
settings.belowGapMm       = 3;
settings.belowWindowMm    = 6;
settings.belowWindowMinMm = 3;

% Reach step and reading along the predicted bone line.
settings.reachSigmaMm    = 1.5;
settings.sampleSpacingMm = 0.1;

% Incidence weighting of the sample points.
settings.incidenceWeightExponent = 14;
end
