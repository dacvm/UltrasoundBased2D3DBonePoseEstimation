function blurredImage = blurImageWithGaussian(image, sigmaAlongWidthPx, sigmaAlongHeightPx)
%BLURIMAGEWITHGAUSSIAN Separable Gaussian blur with its own width per image axis.
% The bone-likelihood map blurs images in two different ways: along depth
% only (the reflection score R, sigma along the width is 0) and in both
% directions (the reach step). The framework already has exactly this blur,
% but as a local function inside smoothUltrasoundImages.m, which can only
% use one sigma in mm for both axes. This dev copy takes the two sigmas
% separately. In the move phase it replaces that local function, so both
% callers share one file.
%
% Like the framework blur, it does not darken the image borders: near an
% edge, part of the kernel falls outside the image, and the result is
% divided by the share of the kernel that fell inside. A bone echo close to
% the top or bottom of the image therefore keeps its full brightness.
%
% Inputs:
%   image              - 2D numeric image stored as [column, row], like
%                        plane.image: dimension 1 runs along the image width,
%                        dimension 2 along the depth.
%   sigmaAlongWidthPx  - Gaussian standard deviation along dimension 1, in
%                        pixels. 0 leaves that axis unchanged.
%   sigmaAlongHeightPx - Gaussian standard deviation along dimension 2
%                        (depth), in pixels. 0 leaves that axis unchanged.
%
% Output:
%   blurredImage       - Blurred image as double, same size as image.

image = double(image);

% With both sigmas at zero there is nothing to blur, and skipping the
% convolutions keeps the "off" setting exact.
if sigmaAlongWidthPx == 0 && sigmaAlongHeightPx == 0
    blurredImage = image;
    return;
end

% A 2D Gaussian is the product of two 1D Gaussians, so blurring along one
% dimension and then the other gives the full 2D blur at a fraction of the
% cost. The column kernel acts along dimension 1, the row kernel along 2.
kernelAlongWidth  = gaussianKernel(sigmaAlongWidthPx);
kernelAlongHeight = gaussianKernel(sigmaAlongHeightPx).';

% conv2 treats everything outside the image as zero, which would darken
% the borders. Blurring an all-ones image with the same kernels measures how
% much of the kernel fell inside the image at every pixel, and dividing by
% it turns each border value back into a proper weighted average.
blurredSum   = conv2(conv2(image, kernelAlongWidth, 'same'), kernelAlongHeight, 'same');
insideWeight = conv2(conv2(ones(size(image)), kernelAlongWidth, 'same'), kernelAlongHeight, 'same');
blurredImage = blurredSum ./ insideWeight;
end


%%

function kernel = gaussianKernel(sigmaPx)
%GAUSSIANKERNEL Normalized 1D Gaussian kernel as a column vector.
% sigmaPx is the standard deviation in pixels. A zero sigma returns the
% one-tap kernel 1, which leaves that image axis unchanged.

if sigmaPx == 0
    kernel = 1;
    return;
end

% Three standard deviations on each side hold more than 99.7% of the
% Gaussian, so cutting the tails there does not change the result visibly.
halfWidthPx = ceil(3 * sigmaPx);
offsetsPx   = (-halfWidthPx:halfWidthPx).';
kernel      = exp(-offsetsPx.^2 / (2 * sigmaPx^2));
kernel      = kernel / sum(kernel);
end
