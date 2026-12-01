function [segmentationFigure, segmentationResults] = launchBoneSegmentationTools(ultrasoundSequence, outputDirectory, sourceUltrasoundFile)
%LAUNCHBONESEGMENTATIONTOOLS Open the ultrasound segmentation mock-up.
% This function opens an interactive window in which a user walks through an
% ultrasound sequence, tunes a simple three-stage image-processing pipeline
% (preprocessing, thresholding, post-processing), optionally limits the
% result to a hand-drawn area, and exports the 2D bone-boundary pixels of
% every image. It lets the team try the intended user workflow before a
% validated bone-specific segmentation method exists.
%
% Inputs:
%   ultrasoundSequence : Source-directory group struct vector. Every group
%                        contains name, bone, path, and data. Each data record
%                        contains sourceIndex and plane, where plane supplies
%                        the stored image, physical dimensions, and metadata.
%   outputDirectory    : Existing directory suggested by the MAT-file export
%                        dialog when the user presses Export.
%   sourceUltrasoundFile : Full path of the MAT-file that supplied
%                          ultrasoundSequence. The export stores this path so
%                          later processing can identify the source dataset.
%
% Outputs:
%   segmentationFigure : Handle to the non-blocking uifigure that owns the
%                        tabbed tables, image preview, controls, and state.
%   segmentationResults: Source-directory groups returned after the first
%                        successful export when this second output is requested.
%                        Each group retains name, bone, path, and grouped result
%                        data. Closing before export returns an empty struct.
%                        With one output, the UI stays non-blocking.
%
% How the file reads, top to bottom:
%   1. The input is checked and copied into flat arrays, one slot per image,
%      so every image can be addressed by a single index.
%   2. One small metadata table is prepared for every source directory.
%   3. The window is built in three columns: tables | image | controls.
%   4. The first image is shown and, if asked, the call waits for the user.
%   5. Nested functions follow. They are the button and slider callbacks,
%      and they share every variable defined above, which is how the window
%      remembers its state between clicks.
%   6. Ordinary local functions close the file. They share nothing and hold
%      the pure image-processing and validation steps.

% A caller that asks for two outputs wants the finished results, so the
% function will later pause until the user exports or closes. Until then
% the result starts as an empty group array with the final field layout.
shouldWaitForSegmentationResults = nargout >= 2;
segmentationResults = struct('name', {}, 'bone', {}, 'path', {}, 'data', {});

%% VALIDATE AND PREPARE THE INPUT DATA

% The export dialog and the callbacks all expect one plain character path,
% so the directory is converted once here instead of in every callback.
outputDirectory = char(string(outputDirectory));

% Every field the window relies on is checked before any graphics exist,
% so bad input fails with a clear message instead of a half-built window.
validateBoneSegmentationInputs(ultrasoundSequence, outputDirectory);

% The input is grouped by source directory, but the processing code is far
% simpler when every image has one "flat" index. These lookup arrays
% translate between the two views:
%   stateIndicesByGroup{g} : flat indices of the images in group g
%   groupIndexByState(i)   : group that flat image i belongs to
%   localIndexByState(i)   : position of flat image i inside its group
numberOfGroups        = numel(ultrasoundSequence);
numberOfImagesByGroup = arrayfun(@(sequenceGroup) numel(sequenceGroup.data), ultrasoundSequence);
numberOfImages        = sum(numberOfImagesByGroup);
stateIndicesByGroup   = cell(1, numberOfGroups);
groupIndexByState     = zeros(1, numberOfImages);
localIndexByState     = zeros(1, numberOfImages);

% To preallocate the flat image array, MATLAB needs one example record.
% Validation guarantees at least one image somewhere, so the first record
% of the first non-empty group serves as that template.
firstNonemptyGroupIndex = find(numberOfImagesByGroup > 0, 1);
firstUltrasoundRecord   = ultrasoundSequence(firstNonemptyGroupIndex).data(1);
flatRecordTemplate      = struct('sourceIndex', firstUltrasoundRecord.sourceIndex, 'plane', firstUltrasoundRecord.plane);
flatUltrasoundSequence  = repmat(flatRecordTemplate, 1, numberOfImages);

% Each group now receives the next run of free flat indices, in order, so
% the flat array lists group 1's images first, then group 2's, and so on.
nextStateIndex = 1;
for groupIndex = 1:numberOfGroups
    % The group's run of flat indices is recorded even when it is empty,
    % because empty groups still get a tab and need an (empty) entry.
    currentGroupImageCount = numberOfImagesByGroup(groupIndex);
    currentStateIndices    = nextStateIndex:(nextStateIndex + currentGroupImageCount - 1);
    stateIndicesByGroup{groupIndex} = currentStateIndices;
    if currentGroupImageCount == 0
        continue;
    end

    % Only sourceIndex and plane are copied. Records may carry unrelated
    % extra fields, and copying field by field keeps those from making
    % groups incompatible with the shared flat array.
    currentGroupData = reshape(ultrasoundSequence(groupIndex).data, 1, []);
    for localImageIndex = 1:currentGroupImageCount
        currentStateIndex = currentStateIndices(localImageIndex);
        flatUltrasoundSequence(currentStateIndex).sourceIndex = currentGroupData(localImageIndex).sourceIndex;
        flatUltrasoundSequence(currentStateIndex).plane       = currentGroupData(localImageIndex).plane;
    end

    % With the images copied, the reverse lookups are filled in and the
    % counter moves past this group's run of indices.
    groupIndexByState(currentStateIndices) = groupIndex;
    localIndexByState(currentStateIndices) = 1:currentGroupImageCount;
    nextStateIndex = nextStateIndex + currentGroupImageCount;
end

% With the images in place, the starting parameters are derived from the
% first image. Only the threshold depends on the data; everything else
% starts neutral. All three copies begin equal and drift apart later.
defaultParameters       = createDefaultProcessingParameters(flatUltrasoundSequence(1).plane.image);
lastCommittedParameters = defaultParameters;
currentParameters       = defaultParameters;

% Accepted ("committed") results are stored apart from the live preview,
% so moving a slider never overwrites a result until the user navigates
% away or exports. One slot per image is prepared up front.
committedParameters                 = repmat(defaultParameters, 1, numberOfImages);
committedMasks                      = cell(1, numberOfImages);
committedCoordinates                = cell(1, numberOfImages);
committedSegmentationAreaMasks      = cell(1, numberOfImages);
committedUsesCustomSegmentationArea = false(1, numberOfImages);
isImageProcessed                    = false(1, numberOfImages);
pointCounts                         = zeros(numberOfImages, 1);
statusValues                        = repmat("Unprocessed", numberOfImages, 1);
areaStatusValues                    = repmat("Full", numberOfImages, 1);

% Blob quality is an ordered category, so sorting the table column puts
% the rows that need attention before the good ones. Every image starts
% as None because nothing has been reviewed yet.
blobQualityCategoryNames = {'None', 'No blobs', 'Bad', 'Fair', 'Good'};
blobQualityValues = categorical(repmat({'None'}, numberOfImages, 1), blobQualityCategoryNames, 'Ordinal', true);

% The session opens on flat image 1, which is the first image of the first
% non-empty group. Each group also remembers the last row the user visited,
% so returning to a tab brings back the same image.
currentImageIndex = 1;
activeGroupIndex  = groupIndexByState(currentImageIndex);
hasActiveImage    = true;
lastSelectedLocalIndexByGroup = zeros(1, numberOfGroups);
lastSelectedLocalIndexByGroup(activeGroupIndex) = localIndexByState(currentImageIndex);

% These variables hold the live preview of the image on screen. They are
% recalculated after every control change and only copied into the
% committed arrays when the user leaves the image.
currentPreviewImage               = uint8([]);
currentPreviewMask                = false(0, 0);
currentPreviewCoordinates         = zeros(0, 2);
currentSegmentationAreaMask       = true(size(flatUltrasoundSequence(1).plane.image.'));
currentUsesCustomSegmentationArea = false;

% Two flags remember whether there is unsaved work, so the close warning
% only appears when something could actually be lost.
currentImageHasUserEdits      = false;
hasUnexportedCommittedChanges = false;

% Three guard flags mark a long operation in progress. While one is true,
% the other callbacks return early, so two operations can never change the
% shared state at the same time.
isSynchronizingTableSelection = false;
isDrawingSegmentationArea     = false;
isApplyingParameters          = false;

%% BUILD THE GROUPED TABLE DATA

% Each source directory gets its own table of small metadata. Images and
% masks are far too large for a UI table, so they stay in the flat arrays.
tableDataByGroup = cell(1, numberOfGroups);
for groupIndex = 1:numberOfGroups
    % The table columns are preallocated at the group's size before the
    % records are read one by one.
    currentStateIndices = stateIndicesByGroup{groupIndex};
    currentImageCount   = numel(currentStateIndices);
    sequencePositions   = (1:currentImageCount).';
    sourceIndices       = zeros(currentImageCount, 1);
    boneCodes           = strings(currentImageCount, 1);
    snapshotGroups      = strings(currentImageCount, 1);

    % Every record contributes its identity and labels to one table row.
    for localImageIndex = 1:currentImageCount
        currentRecord = ultrasoundSequence(groupIndex).data(localImageIndex);
        currentPlane  = currentRecord.plane;
        sourceIndices(localImageIndex)  = double(currentRecord.sourceIndex);
        boneCodes(localImageIndex)      = string(currentPlane.bone);
        snapshotGroups(localImageIndex) = string(currentPlane.snapshotName);
    end

    % The table combines the metadata (first line) with the processing
    % state (second line). SequencePosition is the row's position inside
    % its group, and it stays attached to the row when the user sorts.
    tableDataByGroup{groupIndex} = table( ...
        sequencePositions, sourceIndices, boneCodes, snapshotGroups, ...
        statusValues(currentStateIndices), blobQualityValues(currentStateIndices), areaStatusValues(currentStateIndices), pointCounts(currentStateIndices), ...
        'VariableNames', {'SequencePosition', 'SourceIndex', 'Bone', 'SnapshotGroup', 'Status', 'BlobQuality', 'Area', 'PointCount'});
end

%% CREATE THE THREE-COLUMN USER INTERFACE
% Every UI constructor below has the same shape: the parent (and any fixed
% type argument) on the first line, then one 'Name', value pair per line.

% The window is wide so the table, the image, and the controls are all
% visible at once. The key and close callbacks are attached right away.
segmentationFigure = uifigure( ...
    'Name', 'Semi-Automatic Bone Segmentation Tool', ...
    'Position', [20, 60, 1880, 900], ...
    'WindowKeyPressFcn', @handleKeyboardShortcut, ...
    'CloseRequestFcn', @handleCloseRequest, ...
    'Tag', 'bone_segmentation_tool_figure');

% A three-column grid splits the window. The image takes the flexible middle
% column, while the table and controls keep fixed widths for readable labels.
mainGrid = uigridlayout(segmentationFigure, [1, 3], ...
    'ColumnWidth', {650, '1x', 420}, ...
    'Padding', [10, 10, 10, 10], ...
    'ColumnSpacing', 10);

% The left column starts with a titled panel, so a first-time user sees at
% once that this column is about the sequence and its source directories.
tablePanel = uipanel(mainGrid, ...
    'Title', 'Ultrasound Sequence by Source Directory', ...
    'Tag', 'bone_segmentation_table_panel');
tablePanel.Layout.Row    = 1;
tablePanel.Layout.Column = 1;
tableGrid = uigridlayout(tablePanel, [1, 1], 'Padding', [5, 5, 5, 5]);

% Inside that panel, a tab group will hold one tab per source directory.
% The tab and table handles are preallocated so the loop below can fill
% them by group index.
sequenceTabGroup = uitabgroup(tableGrid, 'Tag', 'bone_segmentation_sequence_tab_group');
sequenceTabs     = gobjects(1, numberOfGroups);
sequenceTables   = gobjects(1, numberOfGroups);

% All tables share one set of quality badge styles and one tooltip, so the
% colors and their meaning are the same in every tab.
blobQualityStyles = createBlobQualityStyles();
blobQualityTooltip = sprintf(['Blob quality uses 8-connected regions in the final segmentation mask.\n' ...
                              'Good: 1 | Fair: 2-5 | Bad: more than 5 | No blobs: 0 | None: unprocessed']);

% Now each source directory receives its tab and table.
for groupIndex = 1:numberOfGroups
    % The tab shows the directory name, and its UserData stores the group
    % index, so callbacks can tell which group a tab belongs to without
    % parsing its visible title.
    sequenceTabs(groupIndex) = uitab(sequenceTabGroup, ...
        'Title', char(string(ultrasoundSequence(groupIndex).name)), ...
        'Tag', sprintf('bone_segmentation_sequence_tab_%d', groupIndex));
    sequenceTabs(groupIndex).UserData = groupIndex;

    % A one-cell grid makes the table fill its tab when the window resizes.
    % The table is read-only, sortable, and selects one whole row at a time.
    currentTabGrid = uigridlayout(sequenceTabs(groupIndex), [1, 1], 'Padding', [0, 0, 0, 0]);
    currentTableData = tableDataByGroup{groupIndex};
    sequenceTables(groupIndex) = uitable(currentTabGrid, ...
        'Data', currentTableData, ...
        'ColumnName', {'Position', 'Source', 'Bone', 'Snapshot group', 'Status', 'Blob quality', 'Area', 'Points'}, ...
        'ColumnWidth', {65, 60, 45, 110, 80, 115, 65, 55}, ...
        'ColumnEditable', false(1, width(currentTableData)), ...
        'ColumnSortable', true(1, width(currentTableData)), ...
        'SelectionType', 'row', ...
        'Multiselect', 'off', ...
        'Tooltip', blobQualityTooltip, ...
        'Tag', sprintf('bone_segmentation_sequence_table_%d', groupIndex));
    sequenceTables(groupIndex).UserData = groupIndex;

    % Every row starts with the gray "None" badge. An empty table simply
    % receives no styles.
    applyBlobQualityTableStyles(sequenceTables(groupIndex), blobQualityStyles);

    % An empty group keeps its tab so the user can see the directory exists,
    % but its table is disabled because there is nothing to select.
    if numberOfImagesByGroup(groupIndex) == 0
        sequenceTables(groupIndex).Enable = 'off';
    end
end

% The middle column holds one axes that is reused for every image, which is
% much faster than creating new graphics each time the user navigates.
% The axes are labeled in millimeters because the image is drawn at its
% physical size.
imagePanel = uipanel(mainGrid, ...
    'Title', 'Ultrasound Image', ...
    'Tag', 'bone_segmentation_image_panel');
imagePanel.Layout.Row    = 1;
imagePanel.Layout.Column = 2;
imageGrid = uigridlayout(imagePanel, [1, 1], 'Padding', [5, 5, 5, 5]);
imageAxes = uiaxes(imageGrid, 'Tag', 'bone_segmentation_image_axes');
xlabel(imageAxes, 'Width (mm)');
ylabel(imageAxes, 'Height (mm)');
box(imageAxes, 'on');
colormap(imageAxes, gray(256));

% The right column is a four-row grid, one row per processing stage, so the
% controls read top to bottom in the order the pipeline applies them. The
% last row ('fit') is only as tall as its buttons, leaving no empty space.
parametersGrid = uigridlayout(mainGrid, [4, 1], ...
    'RowHeight', {190, 220, '1x', 'fit'}, ...
    'Padding', [0, 0, 0, 0], ...
    'RowSpacing', 6);
parametersGrid.Layout.Row    = 1;
parametersGrid.Layout.Column = 3;

%% CREATE THE PREPROCESSING CONTROLS
% Every parameter below gets a label, a numeric field, and a slider. The
% field and the slider call the same update function, which keeps the two
% in sync. Sliders also report while being dragged (ValueChangingFcn), so
% the preview updates live.

% The first stage adjusts brightness and contrast before thresholding, and
% its panel lays out two label/field rows, each followed by a slider row.
preprocessingPanel = uipanel(parametersGrid, ...
    'Title', 'Preprocessing', ...
    'Tag', 'bone_segmentation_preprocessing_panel');
preprocessingPanel.Layout.Row    = 1;
preprocessingPanel.Layout.Column = 1;
preprocessingGrid = uigridlayout(preprocessingPanel, [4, 3], ...
    'RowHeight', {24, 42, 24, 42}, ...
    'ColumnWidth', {95, '1x', 75}, ...
    'Padding', [8, 8, 8, 8], ...
    'RowSpacing', 4);

% Brightness shifts every intensity up or down, which helps when the echo
% of the bone is too dim or too bright for a good threshold.
brightnessLabel = uilabel(preprocessingGrid, ...
    'Text', 'Brightness', ...
    'Tooltip', 'Add an intensity offset before thresholding.');
brightnessLabel.Layout.Row    = 1;
brightnessLabel.Layout.Column = [1, 2];

% The numeric field lets the user type an exact brightness value.
brightnessField = uieditfield(preprocessingGrid, 'numeric', ...
    'Limits', [-100, 100], ...
    'Value', currentParameters.brightness, ...
    'ValueDisplayFormat', '%.0f', ...
    'ValueChangedFcn', @(source, ~) updateContinuousParameter('brightness', source.Value), ...
    'Tag', 'bone_segmentation_brightness_field');
brightnessField.Layout.Row    = 1;
brightnessField.Layout.Column = 3;

% The slider gives quick, live control over the same brightness value.
brightnessSlider = uislider(preprocessingGrid, ...
    'Limits', [-100, 100], ...
    'Value', currentParameters.brightness, ...
    'MajorTicks', [-100, -50, 0, 50, 100], ...
    'ValueChangingFcn', @(~, eventData) updateContinuousParameter('brightness', eventData.Value), ...
    'ValueChangedFcn', @(source, ~) updateContinuousParameter('brightness', source.Value), ...
    'Tag', 'bone_segmentation_brightness_slider');
brightnessSlider.Layout.Row    = 2;
brightnessSlider.Layout.Column = [1, 3];

% Contrast stretches or squeezes intensities around mid-gray, which
% separates the bright bone echo from the darker tissue around it.
contrastLabel = uilabel(preprocessingGrid, ...
    'Text', 'Contrast', ...
    'Tooltip', 'Scale intensities around mid-gray before thresholding.');
contrastLabel.Layout.Row    = 3;
contrastLabel.Layout.Column = [1, 2];

% Contrast is a scale factor, so its field shows two decimals.
contrastField = uieditfield(preprocessingGrid, 'numeric', ...
    'Limits', [0.25, 3.00], ...
    'Value', currentParameters.contrast, ...
    'ValueDisplayFormat', '%.2f', ...
    'ValueChangedFcn', @(source, ~) updateContinuousParameter('contrast', source.Value), ...
    'Tag', 'bone_segmentation_contrast_field');
contrastField.Layout.Row    = 3;
contrastField.Layout.Column = 3;

% The matching contrast slider spans the same limits as the field.
contrastSlider = uislider(preprocessingGrid, ...
    'Limits', [0.25, 3.00], ...
    'Value', currentParameters.contrast, ...
    'MajorTicks', [0.25, 1.00, 2.00, 3.00], ...
    'ValueChangingFcn', @(~, eventData) updateContinuousParameter('contrast', eventData.Value), ...
    'ValueChangedFcn', @(source, ~) updateContinuousParameter('contrast', source.Value), ...
    'Tag', 'bone_segmentation_contrast_slider');
contrastSlider.Layout.Row    = 4;
contrastSlider.Layout.Column = [1, 3];

%% CREATE THE SEGMENTATION CONTROLS

% Once the image is adjusted, the second stage decides which pixels count as
% bone. Its panel holds the threshold controls and the area tools.
segmentationPanel = uipanel(parametersGrid, ...
    'Title', 'Segmentation', ...
    'Tag', 'bone_segmentation_threshold_panel');
segmentationPanel.Layout.Row    = 2;
segmentationPanel.Layout.Column = 1;
segmentationGrid = uigridlayout(segmentationPanel, [5, 3], ...
    'RowHeight', {24, 42, 30, 24, 30}, ...
    'ColumnWidth', {95, '1x', 75}, ...
    'Padding', [8, 8, 8, 8], ...
    'RowSpacing', 4);

% Every pixel at or above the threshold becomes foreground, so this one
% number has the largest effect on the result.
thresholdLabel = uilabel(segmentationGrid, ...
    'Text', 'Threshold', ...
    'Tooltip', 'Keep preprocessed pixels at or above this value.');
thresholdLabel.Layout.Row    = 1;
thresholdLabel.Layout.Column = [1, 2];

% The image holds uint8 values, so the threshold field accepts 0 to 255.
thresholdField = uieditfield(segmentationGrid, 'numeric', ...
    'Limits', [0, 255], ...
    'Value', currentParameters.threshold, ...
    'ValueDisplayFormat', '%.0f', ...
    'ValueChangedFcn', @(source, ~) updateContinuousParameter('threshold', source.Value), ...
    'Tag', 'bone_segmentation_threshold_field');
thresholdField.Layout.Row    = 1;
thresholdField.Layout.Column = 3;

% The threshold slider covers the same 0-255 range for live tuning.
thresholdSlider = uislider(segmentationGrid, ...
    'Limits', [0, 255], ...
    'Value', currentParameters.threshold, ...
    'MajorTicks', [0, 64, 128, 192, 255], ...
    'ValueChangingFcn', @(~, eventData) updateContinuousParameter('threshold', eventData.Value), ...
    'ValueChangedFcn', @(source, ~) updateContinuousParameter('threshold', source.Value), ...
    'Tag', 'bone_segmentation_threshold_slider');
thresholdSlider.Layout.Row    = 2;
thresholdSlider.Layout.Column = [1, 3];

% When the user has no good starting point, this button computes one
% automatically with Otsu's method on the current image.
autoThresholdButton = uibutton(segmentationGrid, 'push', ...
    'Text', 'Auto threshold (Otsu)', ...
    'ButtonPushedFcn', @handleAutoThreshold, ...
    'Tag', 'bone_segmentation_auto_threshold_button');
autoThresholdButton.Layout.Row    = 3;
autoThresholdButton.Layout.Column = [1, 3];

% Below the threshold, a status line tells the user whether the result is
% limited to a hand-drawn area or uses the full image.
areaStatusLabel = uilabel(segmentationGrid, ...
    'Text', 'Area: Full image', ...
    'FontWeight', 'bold', ...
    'VerticalAlignment', 'center', ...
    'Tag', 'bone_segmentation_area_status_label');
areaStatusLabel.Layout.Row    = 4;
areaStatusLabel.Layout.Column = [1, 3];

% The two area buttons share the last row, side by side.
areaButtonsGrid = uigridlayout(segmentationGrid, [1, 2], ...
    'RowHeight', {'1x'}, ...
    'ColumnWidth', {'1x', '1x'}, ...
    'Padding', [0, 0, 0, 0], ...
    'ColumnSpacing', 6);
areaButtonsGrid.Layout.Row    = 5;
areaButtonsGrid.Layout.Column = [1, 3];

% "Draw area" lets the user outline the region where bone is expected, so
% bright echoes elsewhere in the image are ignored.
drawAreaButton = uibutton(areaButtonsGrid, 'push', ...
    'Text', 'Draw area', ...
    'Tooltip', 'Draw or replace the segmentation area (D).', ...
    'ButtonPushedFcn', @handleDrawSegmentationArea, ...
    'Tag', 'bone_segmentation_draw_area_button');
drawAreaButton.Layout.Row    = 1;
drawAreaButton.Layout.Column = 1;

% "Use full image" removes a drawn area again. It starts disabled because
% there is no custom area to remove yet.
useFullImageButton = uibutton(areaButtonsGrid, 'push', ...
    'Text', 'Use full image', ...
    'Enable', 'off', ...
    'ButtonPushedFcn', @handleUseFullImage, ...
    'Tag', 'bone_segmentation_use_full_image_button');
useFullImageButton.Layout.Row    = 1;
useFullImageButton.Layout.Column = 2;

%% CREATE THE POST-PROCESSING CONTROLS

% The third stage cleans the raw threshold mask with morphology, and its
% panel stacks three label/field rows, each followed by a slider row.
postprocessingPanel = uipanel(parametersGrid, ...
    'Title', 'Post-processing', ...
    'Tag', 'bone_segmentation_postprocessing_panel');
postprocessingPanel.Layout.Row    = 3;
postprocessingPanel.Layout.Column = 1;
postprocessingGrid = uigridlayout(postprocessingPanel, [6, 3], ...
    'RowHeight', {24, '1x', 24, '1x', 24, '1x'}, ...
    'ColumnWidth', {150, '1x', 85}, ...
    'Padding', [8, 8, 8, 8], ...
    'RowSpacing', 4);

% The minimum-area slider needs a finite upper limit to stay usable, so it
% is capped here. The numeric field shares the same limit.
minimumRegionAreaSliderMaximum = 1000;

% Opening shaves off thin protrusions and specks before anything else.
openingRadiusLabel = uilabel(postprocessingGrid, ...
    'Text', 'Opening radius (px)', ...
    'Tooltip', 'Remove small protrusions and isolated foreground details.');
openingRadiusLabel.Layout.Row    = 1;
openingRadiusLabel.Layout.Column = [1, 2];

% Radii are whole pixels, so the field shows no decimals.
openingRadiusField = uieditfield(postprocessingGrid, 'numeric', ...
    'Limits', [0, 10], ...
    'Value', currentParameters.openingRadius, ...
    'ValueDisplayFormat', '%.0f', ...
    'ValueChangedFcn', @(source, ~) updateDiscreteParameter('openingRadius', source.Value), ...
    'Tag', 'bone_segmentation_opening_radius_field');
openingRadiusField.Layout.Row    = 1;
openingRadiusField.Layout.Column = 3;

% The opening slider mirrors the field for quick, live changes.
openingRadiusSlider = uislider(postprocessingGrid, ...
    'Limits', [0, 10], ...
    'Value', currentParameters.openingRadius, ...
    'MajorTicks', [0, 5, 10], ...
    'ValueChangingFcn', @(~, eventData) updateDiscreteParameter('openingRadius', eventData.Value), ...
    'ValueChangedFcn', @(source, ~) updateDiscreteParameter('openingRadius', source.Value), ...
    'Tag', 'bone_segmentation_opening_radius_slider');
openingRadiusSlider.Layout.Row    = 2;
openingRadiusSlider.Layout.Column = [1, 3];

% Closing then does the opposite job, bridging small gaps along the bone.
closingRadiusLabel = uilabel(postprocessingGrid, ...
    'Text', 'Closing radius (px)', ...
    'Tooltip', 'Join nearby foreground details and close narrow gaps.');
closingRadiusLabel.Layout.Row    = 3;
closingRadiusLabel.Layout.Column = [1, 2];

% Like opening, the closing radius is typed as a whole number of pixels.
closingRadiusField = uieditfield(postprocessingGrid, 'numeric', ...
    'Limits', [0, 10], ...
    'Value', currentParameters.closingRadius, ...
    'ValueDisplayFormat', '%.0f', ...
    'ValueChangedFcn', @(source, ~) updateDiscreteParameter('closingRadius', source.Value), ...
    'Tag', 'bone_segmentation_closing_radius_field');
closingRadiusField.Layout.Row    = 3;
closingRadiusField.Layout.Column = 3;

% The closing slider mirrors its field in the same way.
closingRadiusSlider = uislider(postprocessingGrid, ...
    'Limits', [0, 10], ...
    'Value', currentParameters.closingRadius, ...
    'MajorTicks', [0, 5, 10], ...
    'ValueChangingFcn', @(~, eventData) updateDiscreteParameter('closingRadius', eventData.Value), ...
    'ValueChangedFcn', @(source, ~) updateDiscreteParameter('closingRadius', source.Value), ...
    'Tag', 'bone_segmentation_closing_radius_slider');
closingRadiusSlider.Layout.Row    = 4;
closingRadiusSlider.Layout.Column = [1, 3];

% Finally, any connected region smaller than the minimum area is dropped,
% which removes leftover noise blobs.
minimumAreaLabel = uilabel(postprocessingGrid, ...
    'Text', 'Minimum region area (px)', ...
    'Tooltip', 'Remove connected foreground regions smaller than this area.');
minimumAreaLabel.Layout.Row    = 5;
minimumAreaLabel.Layout.Column = [1, 2];

% The field uses the capped maximum defined above.
minimumAreaField = uieditfield(postprocessingGrid, 'numeric', ...
    'Limits', [0, minimumRegionAreaSliderMaximum], ...
    'Value', currentParameters.minimumRegionArea, ...
    'ValueDisplayFormat', '%.0f', ...
    'ValueChangedFcn', @(source, ~) updateDiscreteParameter('minimumRegionArea', source.Value), ...
    'Tag', 'bone_segmentation_minimum_area_field');
minimumAreaField.Layout.Row    = 5;
minimumAreaField.Layout.Column = 3;

% The minimum-area slider shares the same capped range.
minimumAreaSlider = uislider(postprocessingGrid, ...
    'Limits', [0, minimumRegionAreaSliderMaximum], ...
    'Value', currentParameters.minimumRegionArea, ...
    'MajorTicks', [0, 1000, 2000, 3000, 4000, 5000], ...
    'ValueChangingFcn', @(~, eventData) updateDiscreteParameter('minimumRegionArea', eventData.Value), ...
    'ValueChangedFcn', @(source, ~) updateDiscreteParameter('minimumRegionArea', source.Value), ...
    'Tag', 'bone_segmentation_minimum_area_slider');
minimumAreaSlider.Layout.Row    = 6;
minimumAreaSlider.Layout.Column = [1, 3];

%% CREATE THE NAVIGATION AND EXPORT CONTROLS

% The last panel holds the workflow actions: progress, batch processing,
% moving between images, and export.
workflowPanel = uipanel(parametersGrid, ...
    'Title', 'Navigation and Export', ...
    'Tag', 'bone_segmentation_workflow_panel');
workflowPanel.Layout.Row    = 4;
workflowPanel.Layout.Column = 1;

% The four stage panels are collected in one array, so callbacks can lock
% or unlock the whole right column with a single set(...) call.
parameterStagePanels = [preprocessingPanel, segmentationPanel, postprocessingPanel, workflowPanel];

% Inside the panel, four rows hold the status label, the parameter actions,
% the navigation buttons, and the export button.
workflowGrid = uigridlayout(workflowPanel, [4, 2], ...
    'RowHeight', {22, 30, 32, 38}, ...
    'ColumnWidth', {'1x', '1x'}, ...
    'Padding', [8, 8, 8, 8], ...
    'RowSpacing', 6, ...
    'ColumnSpacing', 6);

% The status label at the top shows where the user is and how much work is
% done. Its text is filled in by refreshProgressAndNavigation.
workflowStatusLabel = uilabel(workflowGrid, ...
    'Text', '', ...
    'HorizontalAlignment', 'center', ...
    'FontWeight', 'bold', ...
    'Tag', 'bone_segmentation_workflow_status_label');
workflowStatusLabel.Layout.Row    = 1;
workflowStatusLabel.Layout.Column = [1, 2];

% The three parameter actions sit together in one evenly spaced row.
parameterActionGrid = uigridlayout(workflowGrid, [1, 3], ...
    'ColumnWidth', {'1x', '1x', '1x'}, ...
    'Padding', [0, 0, 0, 0], ...
    'ColumnSpacing', 6);
parameterActionGrid.Layout.Row    = 2;
parameterActionGrid.Layout.Column = [1, 2];

% "Reset" brings the current image back to neutral parameters when a
% combination of settings has gone wrong.
resetButton = uibutton(parameterActionGrid, 'push', ...
    'Text', 'Reset', ...
    'ButtonPushedFcn', @handleResetCurrent, ...
    'Tag', 'bone_segmentation_reset_button');
resetButton.Layout.Row    = 1;
resetButton.Layout.Column = 1;

% "Apply to Tab" reprocesses every image of the active directory with the
% current settings, saving the user from tuning each image by hand.
applyParametersToTabButton = uibutton(parameterActionGrid, 'push', ...
    'Text', 'Apply to Tab', ...
    'Tooltip', 'Reprocess every image in the active source-directory tab.', ...
    'ButtonPushedFcn', @handleApplyParametersToTab, ...
    'Tag', 'bone_segmentation_apply_parameters_tab_button');
applyParametersToTabButton.Layout.Row    = 1;
applyParametersToTabButton.Layout.Column = 2;

% "Apply to All" does the same for every image in every tab.
applyParametersToAllButton = uibutton(parameterActionGrid, 'push', ...
    'Text', 'Apply to All', ...
    'Tooltip', 'Reprocess every image using the current parameter values.', ...
    'ButtonPushedFcn', @handleApplyParametersToAll, ...
    'Tag', 'bone_segmentation_apply_parameters_all_button');
applyParametersToAllButton.Layout.Row    = 1;
applyParametersToAllButton.Layout.Column = 3;

% Previous and Next walk through the sequence one image at a time, across
% tab boundaries, and save the current image on the way out.
previousButton = uibutton(workflowGrid, 'push', ...
    'Text', 'Previous', ...
    'Tooltip', 'Show the previous image (A).', ...
    'ButtonPushedFcn', @handlePreviousImage, ...
    'Tag', 'bone_segmentation_previous_button');
previousButton.Layout.Row    = 3;
previousButton.Layout.Column = 1;
nextButton = uibutton(workflowGrid, 'push', ...
    'Text', 'Next', ...
    'Tooltip', 'Show the next image (S).', ...
    'ButtonPushedFcn', @handleNextImage, ...
    'Tag', 'bone_segmentation_next_button');
nextButton.Layout.Row    = 3;
nextButton.Layout.Column = 2;

% The bold export button at the bottom is the end of the workflow: it saves
% every image's result to a MAT-file.
exportButton = uibutton(workflowGrid, 'push', ...
    'Text', 'Export segmentation results', ...
    'FontWeight', 'bold', ...
    'ButtonPushedFcn', @handleExport, ...
    'Tag', 'bone_segmentation_export_button');
exportButton.Layout.Row    = 4;
exportButton.Layout.Column = [1, 2];

%% SELECT AND DISPLAY THE FIRST IMAGE

% With the window complete, the first image's tab and row are selected and
% the image is drawn. The table and tab callbacks are attached only after
% this, so the setup itself is never mistaken for user navigation.
sequenceTabGroup.SelectedTab = sequenceTabs(activeGroupIndex);
sequenceTables(activeGroupIndex).Selection = localIndexByState(currentImageIndex);
loadCurrentImage();
for groupIndex = 1:numberOfGroups
    sequenceTables(groupIndex).SelectionChangedFcn = @handleTableSelection;
end
sequenceTabGroup.SelectionChangedFcn = @handleTabSelection;

% A two-output caller now waits here until the user exports or closes the
% window (both call uiresume). A one-output caller returns right away and
% the window keeps running on its own.
if shouldWaitForSegmentationResults && isvalid(segmentationFigure)
    uiwait(segmentationFigure);
end

%% NESTED CALLBACKS AND HELPERS
% From here on, the window is running and everything happens in response to
% the user. The functions below are nested inside launchBoneSegmentationTools,
% so they read and change its variables directly. That shared workspace is
% the memory of the window: no globals and no hidden state elsewhere.

    function handleKeyboardShortcut(~, eventData)
        %HANDLEKEYBOARDSHORTCUT Route unmodified keys to workflow actions.
        % Keyboard shortcuts let the user review a long sequence quickly: A
        % and S step backward and forward, and D starts drawing an area.
        %
        % Inputs:
        %   ~         : Unused figure source supplied by MATLAB.
        %   eventData : Key event containing Key and Modifier values.
        %
        % Outputs:
        %   None. Recognized keys invoke the existing guarded callbacks.

        % Shortcuts are ignored while another operation is running, and also
        % when a modifier is held, so system combinations like Ctrl+A still
        % behave normally.
        if ~hasActiveImage || isDrawingSegmentationArea || isApplyingParameters || ~isempty(eventData.Modifier)
            return;
        end

        % Each key simply calls the same callback as its button, so the
        % shortcut and the button can never behave differently.
        switch lower(eventData.Key)
            case 'a'
                handlePreviousImage([], []);
            case 's'
                handleNextImage([], []);
            case 'd'
                handleDrawSegmentationArea([], []);
        end
    end

    function handleTabSelection(~, eventData)
        %HANDLETABSELECTION Open the remembered image for a source-directory tab.
        % When the user switches tabs, the image being left is saved and the
        % new tab opens on the row the user last visited there. An empty tab
        % gets a clear message instead of a stale image.
        %
        % Inputs:
        %   ~         : Unused tab-group handle supplied by MATLAB.
        %   eventData : Tab event whose NewValue stores the selected group index.
        %
        % Outputs:
        %   None. The callback changes active group, preview, and control state.

        % A tab change made by the code itself (not the user) is skipped,
        % and so is an event without a target tab. Otherwise the target
        % group is read from the tab's UserData.
        if isSynchronizingTableSelection || isempty(eventData.NewValue)
            return;
        end
        targetGroupIndex = eventData.NewValue.UserData;

        % While drawing or batch processing, the controls belong to the
        % current image, so a tab change is undone immediately.
        if isDrawingSegmentationArea || isApplyingParameters
            isSynchronizingTableSelection = true;
            sequenceTabGroup.SelectedTab = sequenceTabs(activeGroupIndex);
            isSynchronizingTableSelection = false;
            return;
        end

        % Clicking the tab that is already open changes nothing.
        if targetGroupIndex == activeGroupIndex && hasActiveImage
            return;
        end

        % The guard flag stops the table selection made below from starting
        % a second navigation. The try/catch clears the flag again even if
        % loading the image fails, so the window never stays locked.
        isSynchronizingTableSelection = true;
        try
            % The live preview is saved before the user leaves a group that
            % has an image open, and the new group becomes active.
            if hasActiveImage
                commitCurrentImage();
            end
            activeGroupIndex = targetGroupIndex;

            if numberOfImagesByGroup(activeGroupIndex) == 0
                % An empty group has nothing to edit, so the image area shows
                % a message and the processing controls are switched off.
                hasActiveImage = false;
                renderEmptyGroup();
                set(parameterStagePanels, 'Enable', 'off');
                refreshProgressAndNavigation();
            else
                % A populated group reopens on its last visited row. On the
                % first visit (stored index 0) it starts at row 1 instead.
                targetLocalIndex = lastSelectedLocalIndexByGroup(activeGroupIndex);
                if targetLocalIndex < 1 || targetLocalIndex > numberOfImagesByGroup(activeGroupIndex)
                    targetLocalIndex = 1;
                end

                % That row is translated to its flat index, the controls are
                % re-enabled, and the image is loaded and shown.
                currentImageIndex = stateIndicesByGroup{activeGroupIndex}(targetLocalIndex);
                lastSelectedLocalIndexByGroup(activeGroupIndex) = targetLocalIndex;
                hasActiveImage = true;
                set(parameterStagePanels, 'Enable', 'on');
                sequenceTables(activeGroupIndex).Selection = targetLocalIndex;
                loadCurrentImage();
            end
        catch tabChangeError
            isSynchronizingTableSelection = false;
            rethrow(tabChangeError);
        end

        % The tab change is finished, so user events are accepted again.
        isSynchronizingTableSelection = false;
    end

    function handleTableSelection(sourceTable, eventData)
        %HANDLETABLESELECTION Commit the old image and open the selected row.
        % Clicking a row is just another way to navigate, so it goes through
        % the same save-on-leave path as the Previous and Next buttons.
        %
        % Inputs:
        %   sourceTable : Table whose UserData contains its source group index.
        %   eventData   : Selection event containing the selected data row.
        %
        % Outputs:
        %   None. The callback updates the current image and UI state.

        % Selections made by the code itself, or during a long operation,
        % are not user navigation and are ignored.
        if isSynchronizingTableSelection || isDrawingSegmentationArea || isApplyingParameters || isempty(eventData.Selection)
            return;
        end

        % MATLAB reports the row of the underlying Data, even when the table
        % is sorted on screen. A row outside the data is ignored.
        selectedDataRow = eventData.Selection(1);
        currentTableData = sourceTable.Data;
        if selectedDataRow < 1 || selectedDataRow > height(currentTableData)
            return;
        end

        % The row's stored SequencePosition and the table's group index
        % together identify the image, which is then mapped to its flat
        % index and opened.
        targetGroupIndex = sourceTable.UserData;
        targetLocalIndex = currentTableData.SequencePosition(selectedDataRow);
        lastSelectedLocalIndexByGroup(targetGroupIndex) = targetLocalIndex;
        targetImageIndex = stateIndicesByGroup{targetGroupIndex}(targetLocalIndex);
        navigateToImage(targetImageIndex);
    end

    function renderEmptyGroup()
        %RENDEREMPTYGROUP Show a clear state for a group without selected images.
        % Clearing the axes keeps an old image from looking as if it belonged
        % to the empty source-directory tab.
        %
        % Inputs:
        %   None. The active empty group is read from nested callback state.
        %
        % Outputs:
        %   None. The image axes are cleared and replaced with a message.

        % The old image is removed and the axes are hidden.
        cla(imageAxes);
        axis(imageAxes, 'off');

        % A centered message names the empty directory, so the user knows the
        % tab is empty on purpose rather than broken.
        emptyGroupMessage = sprintf('No selected ultrasound images are available in "%s".', char(string(ultrasoundSequence(activeGroupIndex).name)));
        text(imageAxes, 0.5, 0.5, emptyGroupMessage, ...
            'Units', 'normalized', ...
            'HorizontalAlignment', 'center', ...
            'VerticalAlignment', 'middle', ...
            'Interpreter', 'none');
    end

    function setSequenceTablesEnabled(shouldEnable)
        %SETSEQUENCETABLESENABLED Update all populated table interaction states.
        % Drawing and batch processing lock every table at once, and doing it
        % in one place means no tab can be left clickable by mistake.
        %
        % Input:
        %   shouldEnable : Logical scalar requesting populated tables on or off.
        %
        % Outputs:
        %   None. Every populated table is updated; empty tables remain disabled.

        % Each table follows the request, except empty tables, which always
        % stay off because they have nothing to select.
        for groupIndexToUpdate = 1:numberOfGroups
            if shouldEnable && numberOfImagesByGroup(groupIndexToUpdate) > 0
                sequenceTables(groupIndexToUpdate).Enable = 'on';
            else
                sequenceTables(groupIndexToUpdate).Enable = 'off';
            end
        end
    end

    function handleDrawSegmentationArea(~, ~)
        %HANDLEDRAWSEGMENTATIONAREA Draw and store one enclosed freehand area.
        % The user outlines where the bone is expected. Only the final result
        % is clipped to this area; every processing stage still sees the full
        % image.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. The callback updates the current logical area mask and preview.

        % Drawing only makes sense on an open image, and only when no other
        % operation is running.
        if ~hasActiveImage || isDrawingSegmentationArea || isApplyingParameters
            return;
        end

        % While the user draws, everything that could change the image is
        % locked, so the outline cannot end up on a different image. The
        % label tells the user what to do, and drawnow shows it immediately.
        isDrawingSegmentationArea = true;
        setSequenceTablesEnabled(false);
        set(parameterStagePanels, 'Enable', 'off');
        areaStatusLabel.Text = 'Area: Draw an enclosed region on the image';
        drawnow;

        % The ROI handle starts empty, so the error handler below can tell
        % whether there is anything to clean up.
        freehandRoi = [];

        try
            % The axes are in millimeters but the masks are in pixels, so the
            % size of one pixel is worked out first for the conversion back.
            numberOfRows           = size(currentPreviewImage, 1);
            numberOfColumns        = size(currentPreviewImage, 2);
            currentPlane           = flatUltrasoundSequence(currentImageIndex).plane;
            imageWidthMillimeters  = double(currentPlane.W);
            imageHeightMillimeters = double(currentPlane.H);
            pixelWidthMillimeters  = imageWidthMillimeters / numberOfColumns;
            pixelHeightMillimeters = imageHeightMillimeters / numberOfRows;

            % drawfreehand waits here until the user finishes the outline.
            % Drawing is kept inside the image edges, and cyan keeps the area
            % distinct from the red boundary points.
            freehandRoi = drawfreehand(imageAxes, ...
                'Closed', true, ...
                'Color', [0.00, 0.75, 1.00], ...
                'FaceAlpha', 0.10, ...
                'LineWidth', 1.5, ...
                'DrawingArea', [0, 0, imageWidthMillimeters, imageHeightMillimeters], ...
                'LabelVisible', 'off', ...
                'Tag', 'bone_segmentation_freehand_area_roi');

            % Pressing Escape can leave no usable outline. A real area needs
            % a valid ROI with at least three corner points.
            hasUsableRoi = ~isempty(freehandRoi) && isvalid(freehandRoi) && size(freehandRoi.Position, 1) >= 3;
            if hasUsableRoi
                % The outline's millimeter corners are converted to pixel
                % centers and filled into a mask. The drawn shape itself is
                % then removed, because the preview will draw the area edge.
                roiColumns  = freehandRoi.Position(:, 1) / pixelWidthMillimeters + 0.5;
                roiRows     = freehandRoi.Position(:, 2) / pixelHeightMillimeters + 0.5;
                newAreaMask = poly2mask(roiColumns, roiRows, numberOfRows, numberOfColumns);
                delete(freehandRoi);
                freehandRoi = [];

                if any(newAreaMask(:))
                    % The new area replaces the old one, and the preview and
                    % table row are refreshed to show its effect.
                    currentSegmentationAreaMask = logical(newAreaMask);
                    currentUsesCustomSegmentationArea = true;
                    currentImageHasUserEdits = true;
                    renderCurrentPreview();
                    refreshCurrentTableRow();
                else
                    % An outline that covers no pixel would hide everything,
                    % so it is rejected and the previous area stays active.
                    uialert(segmentationFigure, 'The drawn area did not contain any image pixels.', 'Empty segmentation area', 'Icon', 'warning');
                end
            elseif ~isempty(freehandRoi) && isvalid(freehandRoi)
                % A cancelled or too-small outline is simply removed, and the
                % area that was active before drawing stays in place.
                delete(freehandRoi);
            end
        catch drawError
            % If drawing fails, any half-finished outline is removed before
            % the user is told what went wrong.
            if ~isempty(freehandRoi) && isvalid(freehandRoi)
                delete(freehandRoi);
            end
            alertMessage = sprintf('Could not create the segmentation area:\n\n%s', drawError.message);
            uialert(segmentationFigure, alertMessage, 'Area drawing failed', 'Icon', 'error');
        end

        % Whatever happened above (success, cancel, or error), the controls
        % are unlocked again.
        finishSegmentationAreaDrawing();
    end

    function finishSegmentationAreaDrawing()
        %FINISHSEGMENTATIONAREADRAWING Restore controls after freehand drawing.
        % Running this cleanup after every outcome means a cancel or an error
        % can never leave the tables and controls locked.
        %
        % Inputs:
        %   None. The helper uses handles from the parent function workspace.
        %
        % Outputs:
        %   None. It restores controls and refreshes area/navigation labels.

        % Drawing is over. If the window still exists (it may have been
        % closed), the tables and panels are unlocked and the labels updated.
        isDrawingSegmentationArea = false;
        if isvalid(segmentationFigure)
            setSequenceTablesEnabled(true);
            set(parameterStagePanels, 'Enable', 'on');
            refreshSegmentationAreaControls();
            refreshProgressAndNavigation();
        end
    end

    function handleUseFullImage(~, ~)
        %HANDLEUSEFULLIMAGE Remove the custom area from the current image.
        % The current image goes back to using every pixel. Its processing
        % parameters and the areas of other images are left untouched.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. The callback updates the current area state and preview.

        % There is nothing to remove unless a custom area is active and no
        % other operation is running.
        if isDrawingSegmentationArea || isApplyingParameters || ~currentUsesCustomSegmentationArea
            return;
        end

        % An all-true mask means "use the full image". The preview, area
        % controls, and table row are then refreshed to match.
        currentSegmentationAreaMask = true(size(currentPreviewImage));
        currentUsesCustomSegmentationArea = false;
        currentImageHasUserEdits = true;
        renderCurrentPreview();
        refreshSegmentationAreaControls();
        refreshCurrentTableRow();
    end

    function refreshSegmentationAreaControls()
        %REFRESHSEGMENTATIONAREACONTROLS Show the current area mode and actions.
        % After drawing, clearing, cancelling, or navigating, the area label
        % and buttons are brought in line with the current image's area.
        %
        % Inputs:
        %   None. Values come from the current per-image area state.
        %
        % Outputs:
        %   None. It updates the status label and area-action buttons.

        if currentUsesCustomSegmentationArea
            % A custom area shows its size, offers to replace it, and allows
            % going back to the full image.
            areaStatusLabel.Text = sprintf('Area: Custom (%d pixels)', nnz(currentSegmentationAreaMask));
            drawAreaButton.Text = 'Replace area';
            useFullImageButton.Enable = 'on';
        else
            % With the full image in use there is nothing to remove.
            areaStatusLabel.Text = 'Area: Full image';
            drawAreaButton.Text = 'Draw area';
            useFullImageButton.Enable = 'off';
        end

        % Drawing is possible again in both cases.
        drawAreaButton.Enable = 'on';
    end

    function updateContinuousParameter(parameterName, requestedValue)
        %UPDATECONTINUOUSPARAMETER Synchronize a slider/field parameter pair.
        % Brightness, contrast, and threshold each have a slider and a field.
        % Whichever one the user touches, both end up showing the same value
        % and the preview is redrawn.
        %
        % Inputs:
        %   parameterName : Character vector naming brightness, contrast, or
        %                   threshold.
        %   requestedValue: Numeric value requested by a slider or edit field.
        %
        % Outputs:
        %   None. The helper updates currentParameters and redraws the preview.

        % Each case clamps the value to its control limits, stores it in the
        % live parameters, and writes it back to both the slider and the field.
        switch parameterName
            case 'brightness'
                % Brightness is rounded to whole intensity steps, which makes
                % tuning predictable.
                newValue = round(min(max(double(requestedValue), -100), 100));
                currentParameters.brightness = newValue;
                brightnessSlider.Value = newValue;
                brightnessField.Value  = newValue;
            case 'contrast'
                % Contrast stays continuous, because small scale changes
                % visibly affect the result.
                newValue = min(max(double(requestedValue), 0.25), 3.00);
                currentParameters.contrast = newValue;
                contrastSlider.Value = newValue;
                contrastField.Value  = newValue;
            case 'threshold'
                % The image holds whole uint8 values, so a fractional
                % threshold would give the same mask; it is rounded.
                newValue = round(min(max(double(requestedValue), 0), 255));
                currentParameters.threshold = newValue;
                thresholdSlider.Value = newValue;
                thresholdField.Value  = newValue;
            otherwise
                % Only the three names above are wired to controls, so any
                % other name is a programming mistake.
                error('launchBoneSegmentationTools:UnknownContinuousParameter', 'Unknown continuous parameter: %s', parameterName);
        end

        % The preview now differs from what was loaded, so the image is marked
        % as edited and the preview and table row are redrawn.
        currentImageHasUserEdits = true;
        renderCurrentPreview();
        refreshCurrentTableRow();
    end

    function updateDiscreteParameter(parameterName, requestedValue)
        %UPDATEDISCRETEPARAMETER Store an integer post-processing parameter.
        % The morphology radii and the minimum region area are whole numbers
        % of pixels. Each value is rounded and kept within safe limits before
        % the preview is recalculated.
        %
        % Inputs:
        %   parameterName : Character vector naming openingRadius,
        %                   closingRadius, or minimumRegionArea.
        %   requestedValue: Numeric value entered in a field or selected with
        %                   its paired slider.
        %
        % Outputs:
        %   None. The helper updates currentParameters and redraws the preview.

        % As with the continuous parameters, each case clamps, stores, and
        % writes the value back to its slider and field.
        switch parameterName
            case 'openingRadius'
                % The opening radius is limited to 0-10 pixels.
                newValue = round(min(max(double(requestedValue), 0), 10));
                currentParameters.openingRadius = newValue;
                openingRadiusSlider.Value = newValue;
                openingRadiusField.Value  = newValue;
            case 'closingRadius'
                % The closing radius uses the same 0-10 pixel range.
                newValue = round(min(max(double(requestedValue), 0), 10));
                currentParameters.closingRadius = newValue;
                closingRadiusSlider.Value = newValue;
                closingRadiusField.Value  = newValue;
            case 'minimumRegionArea'
                % A region can never be larger than the image, and the slider
                % has its own cap, so the smaller of the two is the limit.
                maximumArea = min(numel(flatUltrasoundSequence(currentImageIndex).plane.image), minimumRegionAreaSliderMaximum);
                newValue = round(min(max(double(requestedValue), 0), maximumArea));
                currentParameters.minimumRegionArea = newValue;
                minimumAreaSlider.Value = newValue;
                minimumAreaField.Value  = newValue;
            otherwise
                % Any other name means a control was wired up wrongly.
                error('launchBoneSegmentationTools:UnknownDiscreteParameter', 'Unknown discrete parameter: %s', parameterName);
        end

        % The image is marked as edited, and its preview and row are redrawn.
        currentImageHasUserEdits = true;
        renderCurrentPreview();
        refreshCurrentTableRow();
    end

    function handleAutoThreshold(~, ~)
        %HANDLEAUTOTHRESHOLD Calculate an Otsu threshold for the current image.
        % The automatic threshold is only computed when the user presses the
        % button, so a threshold the user chose by hand is never replaced
        % behind their back when brightness or contrast change.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. The callback updates the threshold controls and preview.

        % Otsu's method has to see the image exactly as the threshold will,
        % so the current brightness and contrast are applied first. The
        % result is then fed through the normal threshold update.
        currentStoredImage = flatUltrasoundSequence(currentImageIndex).plane.image;
        displayedImage     = currentStoredImage.';
        preprocessedImage  = applyBrightnessAndContrast(displayedImage, currentParameters.brightness, currentParameters.contrast);
        automaticThreshold = calculateAutomaticThreshold(preprocessedImage);
        updateContinuousParameter('threshold', automaticThreshold);
    end

    function handleResetCurrent(~, ~)
        %HANDLERESETCURRENT Restore neutral processing for the current image.
        % Reset gives the user a reliable way out of a bad combination of
        % settings. Only the current image is affected.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. The callback resets controls and redraws the current image.

        % Fresh defaults are calculated for this image (including its own Otsu
        % threshold), then the controls, preview, and table row follow.
        currentStoredImage = flatUltrasoundSequence(currentImageIndex).plane.image;
        currentParameters = createDefaultProcessingParameters(currentStoredImage);
        currentImageHasUserEdits = true;
        writeControlsFromCurrentParameters();
        renderCurrentPreview();
        refreshCurrentTableRow();
    end

    function handleApplyParametersToTab(~, ~)
        %HANDLEAPPLYPARAMETERSTOTAB Reprocess the active directory group.
        % Once the settings look right on one image, the user can apply them
        % to the whole tab at once. Each image keeps its own drawn area.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. A confirmed operation updates only the active tab's images.

        % Batch processing needs an open image and no other running operation.
        if ~hasActiveImage || isDrawingSegmentationArea || isApplyingParameters
            return;
        end

        % The images of the active tab are the targets, and the tab's name is
        % used in the messages.
        targetStateIndices = stateIndicesByGroup{activeGroupIndex};
        activeGroupName = char(string(ultrasoundSequence(activeGroupIndex).name));

        % This replaces the result of every image in the tab, so the user is
        % asked first. Cancel is the default, which makes an accidental click
        % harmless.
        confirmationMessage = sprintf(['Apply the current processing parameters to all %d images in tab "%s"?\n\n' ...
                                       'Per-image custom segmentation areas will be preserved.'], numel(targetStateIndices), activeGroupName);
        confirmation = uiconfirm(segmentationFigure, confirmationMessage, 'Apply parameters to active tab?', ...
            'Options', {'Apply to tab', 'Cancel'}, ...
            'DefaultOption', 2, ...
            'CancelOption', 2, ...
            'Icon', 'warning');
        if strcmp(confirmation, 'Cancel')
            return;
        end

        % After confirmation, the shared batch routine does the actual work.
        applyParametersToStateIndices(targetStateIndices, sprintf('tab "%s"', activeGroupName));
    end

    function handleApplyParametersToAll(~, ~)
        %HANDLEAPPLYPARAMETERSTOALL Reprocess every group with current settings.
        % This is the global version of "Apply to Tab". Both use the same
        % batch routine, so they follow exactly the same rules.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. A confirmed operation updates every internal image state.

        % As before, batch processing needs an open image and a quiet window.
        if ~hasActiveImage || isDrawingSegmentationArea || isApplyingParameters
            return;
        end

        % Every image in every tab will be replaced, so the user confirms
        % first, with Cancel as the safe default.
        confirmationMessage = sprintf(['Apply the current processing parameters to all %d images across every tab?\n\n' ...
                                       'Per-image custom segmentation areas will be preserved.'], numberOfImages);
        confirmation = uiconfirm(segmentationFigure, confirmationMessage, 'Apply parameters to all images?', ...
            'Options', {'Apply to all', 'Cancel'}, ...
            'DefaultOption', 2, ...
            'CancelOption', 2, ...
            'Icon', 'warning');
        if strcmp(confirmation, 'Cancel')
            return;
        end

        % The targets are simply all flat indices.
        applyParametersToStateIndices(1:numberOfImages, 'all tabs');
    end

    function applyParametersToStateIndices(targetStateIndices, scopeText)
        %APPLYPARAMETERSTOSTATEINDICES Reprocess a target set transactionally.
        % All new results are calculated first and only stored once every
        % image has succeeded. If one image fails, nothing is changed, so a
        % tab is never left half updated.
        %
        % Inputs:
        %   targetStateIndices : Internal flat indices selected for processing.
        %   scopeText          : Human-readable scope used in progress messages.
        %
        % Outputs:
        %   None. Successful processing replaces committed target records.

        % New results are collected in "replacement" arrays, one slot per
        % target. The settings are copied once so every image uses the same.
        parametersToApply         = currentParameters;
        numberOfTargets           = numel(targetStateIndices);
        replacementParameters     = repmat(parametersToApply, 1, numberOfTargets);
        replacementMasks          = cell(1, numberOfTargets);
        replacementCoordinates    = cell(1, numberOfTargets);
        replacementAreaMasks      = cell(1, numberOfTargets);
        replacementUsesCustomArea = false(1, numberOfTargets);
        replacementPointCounts    = zeros(numberOfTargets, 1);
        replacementAreaStatus     = repmat("Full", numberOfTargets, 1);
        replacementBlobQuality    = blobQualityValues(targetStateIndices);

        % Each image keeps its own area, which comes from one of three places:
        % the live area of the image on screen, the saved area of an already
        % processed image, or the full image for one never processed.
        for targetPosition = 1:numberOfTargets
            targetStateIndex = targetStateIndices(targetPosition);
            displayedImageSize = size(flatUltrasoundSequence(targetStateIndex).plane.image.');
            if targetStateIndex == currentImageIndex
                replacementAreaMasks{targetPosition}      = currentSegmentationAreaMask;
                replacementUsesCustomArea(targetPosition) = currentUsesCustomSegmentationArea;
            elseif isImageProcessed(targetStateIndex)
                replacementAreaMasks{targetPosition}      = committedSegmentationAreaMasks{targetStateIndex};
                replacementUsesCustomArea(targetPosition) = committedUsesCustomSegmentationArea(targetStateIndex);
            else
                replacementAreaMasks{targetPosition} = true(displayedImageSize);
            end

            % The table's Area column follows whichever area was chosen.
            if replacementUsesCustomArea(targetPosition)
                replacementAreaStatus(targetPosition) = "Custom";
            end
        end

        % From here until the end, the window is locked so the user cannot
        % change anything while the batch runs.
        isApplyingParameters = true;
        setSequenceTablesEnabled(false);
        set(parameterStagePanels, 'Enable', 'off');
        drawnow;

        % The dialog handle starts empty, so cleanup can check whether it
        % was ever opened.
        progressDialog = [];
        try
            % A progress dialog keeps the user informed during a long batch.
            progressDialog = uiprogressdlg(segmentationFigure, ...
                'Title', 'Applying Segmentation Parameters', ...
                'Message', sprintf('Processing image 1 of %d in %s...', numberOfTargets, scopeText), ...
                'Value', 0, ...
                'Cancelable', 'off', ...
                'Indeterminate', 'off');

            % Each target image is processed in turn into its replacement slot.
            for targetPosition = 1:numberOfTargets
                % The dialog text shows which image is being processed.
                targetStateIndex = targetStateIndices(targetPosition);
                progressDialog.Message = sprintf('Processing image %d of %d in %s...', targetPosition, numberOfTargets, scopeText);

                % The pipeline runs on the full image, the result is clipped
                % to the image's area, and its points and quality are noted.
                [~, fullSegmentationMask, fullBoundaryCoordinates] = applyBoneSegmentationPipeline(flatUltrasoundSequence(targetStateIndex).plane.image, parametersToApply);
                [replacementMasks{targetPosition}, replacementCoordinates{targetPosition}] = applySegmentationAreaMask(fullSegmentationMask, fullBoundaryCoordinates, replacementAreaMasks{targetPosition});
                replacementPointCounts(targetPosition) = size(replacementCoordinates{targetPosition}, 1);
                replacementBlobQuality(targetPosition) = classifySegmentationBlobQuality(replacementMasks{targetPosition});

                % The progress bar moves on, and limitrate keeps redraws cheap.
                progressDialog.Value = targetPosition / numberOfTargets;
                drawnow limitrate;
            end
        catch processingError
            % Something failed. Nothing has been stored yet, so rolling back
            % only means closing the dialog and unlocking the window.
            if ~isempty(progressDialog) && isvalid(progressDialog)
                close(progressDialog);
            end
            isApplyingParameters = false;

            % If the window still exists, its controls are restored and the
            % user learns that no image was changed.
            if isvalid(segmentationFigure)
                setSequenceTablesEnabled(true);
                set(parameterStagePanels, 'Enable', 'on');
                refreshSegmentationAreaControls();
                refreshProgressAndNavigation();
                alertMessage = sprintf('No images were updated because processing failed:\n\n%s', processingError.message);
                uialert(segmentationFigure, alertMessage, 'Could not apply parameters', 'Icon', 'error');
            end
            return;
        end

        % Every image succeeded, so the progress dialog can close.
        if ~isempty(progressDialog) && isvalid(progressDialog)
            close(progressDialog);
        end

        % Now the replacements are stored in one go, so all targets change
        % together. The applied settings also become the live and inherited
        % settings, and the batch counts as unexported work.
        committedParameters(targetStateIndices)                 = replacementParameters;
        committedMasks(targetStateIndices)                      = replacementMasks;
        committedCoordinates(targetStateIndices)                = replacementCoordinates;
        committedSegmentationAreaMasks(targetStateIndices)      = replacementAreaMasks;
        committedUsesCustomSegmentationArea(targetStateIndices) = replacementUsesCustomArea;
        isImageProcessed(targetStateIndices)                    = true;
        pointCounts(targetStateIndices)                         = replacementPointCounts;
        statusValues(targetStateIndices)                        = "Processed";
        areaStatusValues(targetStateIndices)                    = replacementAreaStatus;
        blobQualityValues(targetStateIndices)                   = replacementBlobQuality;
        lastCommittedParameters = parametersToApply;
        currentParameters       = parametersToApply;
        currentSegmentationAreaMask       = committedSegmentationAreaMasks{currentImageIndex};
        currentUsesCustomSegmentationArea = committedUsesCustomSegmentationArea(currentImageIndex);
        currentImageHasUserEdits      = false;
        hasUnexportedCommittedChanges = true;

        % The screen catches up with the new state: tables, controls, and
        % the preview of the current image.
        refreshAllGroupTables();
        writeControlsFromCurrentParameters();
        renderCurrentPreview();

        % Finally the window is unlocked and the user is told how many images
        % were updated.
        isApplyingParameters = false;
        setSequenceTablesEnabled(true);
        set(parameterStagePanels, 'Enable', 'on');
        refreshSegmentationAreaControls();
        refreshProgressAndNavigation();
        alertMessage = sprintf('Applied the current parameters to %d image(s) in %s.', numberOfTargets, scopeText);
        uialert(segmentationFigure, alertMessage, 'Parameters applied', 'Icon', 'success');
    end

    function handlePreviousImage(~, ~)
        %HANDLEPREVIOUSIMAGE Move to the preceding ultrasound image.
        % The user can step back to review or correct an earlier result
        % without hunting for it in the table.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. The callback commits and navigates when a previous image exists.

        % The previous image is simply the previous flat index, which may lie
        % in the previous tab. navigateToImage rejects positions before 1.
        if hasActiveImage
            navigateToImage(currentImageIndex - 1);
        end
    end

    function handleNextImage(~, ~)
        %HANDLENEXTIMAGE Move to the following ultrasound image.
        % Stepping forward is the main guided workflow: the current result is
        % saved and the next image appears, ready for tuning.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. The callback commits and navigates when a next image exists.

        % The next image is the next flat index, possibly in the next tab.
        % navigateToImage rejects positions past the last image.
        if hasActiveImage
            navigateToImage(currentImageIndex + 1);
        end
    end

    function navigateToImage(targetImageIndex)
        %NAVIGATETOIMAGE Commit the current result and display a target image.
        % The buttons, the shortcuts, and table clicks all end up here, so
        % every way of moving follows exactly the same save-and-load rules.
        %
        % Input:
        %   targetImageIndex : Stable flat state position to display next.
        %
        % Outputs:
        %   None. The helper updates committed state, table selection, and preview.

        % Requests that are impossible or pointless are ignored: no open
        % image, a running operation, a position outside the sequence, or
        % the image already on screen. The buttons are disabled at the ends,
        % but code can still call this directly.
        if ~hasActiveImage || isDrawingSegmentationArea || isApplyingParameters || ...
                targetImageIndex < 1 || targetImageIndex > numberOfImages || ...
                targetImageIndex == currentImageIndex
            return;
        end

        % The guard flag stops the tab and row changes below from triggering
        % their own callbacks, and the try/catch always clears it again.
        isSynchronizingTableSelection = true;
        try
            % The current image is saved, then the target becomes current and
            % its tab and row are selected so the table follows along. The
            % controls are re-enabled in case the user came from an empty tab.
            commitCurrentImage();
            currentImageIndex = targetImageIndex;
            activeGroupIndex  = groupIndexByState(currentImageIndex);
            targetLocalIndex  = localIndexByState(currentImageIndex);
            lastSelectedLocalIndexByGroup(activeGroupIndex) = targetLocalIndex;
            hasActiveImage = true;
            sequenceTabGroup.SelectedTab = sequenceTabs(activeGroupIndex);
            sequenceTables(activeGroupIndex).Selection = targetLocalIndex;
            set(parameterStagePanels, 'Enable', 'on');
            loadCurrentImage();
        catch navigationError
            isSynchronizingTableSelection = false;
            rethrow(navigationError);
        end

        % Navigation is complete, so user events are accepted again.
        isSynchronizingTableSelection = false;
    end

    function commitCurrentImage()
        %COMMITCURRENTIMAGE Save the live preview as the current image result.
        % Leaving an image means accepting what is on screen. The parameters,
        % area, clipped mask, and boundary points are stored together, so a
        % saved result is always internally consistent.
        %
        % Inputs:
        %   None. Values are read from the current nested callback state.
        %
        % Outputs:
        %   None. The helper updates all committed result containers.

        % First note whether this image already had a saved result.
        wasAlreadyProcessed = isImageProcessed(currentImageIndex);

        % Before overwriting, the live values are compared with the saved
        % ones. Revisiting an image without changing it then does not count
        % as unsaved work. Each line compares one saved value with its live
        % counterpart.
        resultChanged = ~wasAlreadyProcessed || ...
            ~isequaln(committedParameters(currentImageIndex),            currentParameters) || ...
            ~isequaln(committedMasks{currentImageIndex},                 currentPreviewMask) || ...
            ~isequaln(committedCoordinates{currentImageIndex},           currentPreviewCoordinates) || ...
            ~isequaln(committedSegmentationAreaMasks{currentImageIndex}, currentSegmentationAreaMask) || ...
            committedUsesCustomSegmentationArea(currentImageIndex) ~= currentUsesCustomSegmentationArea;

        % The live preview is copied into this image's committed slots.
        committedParameters(currentImageIndex)                 = currentParameters;
        committedMasks{currentImageIndex}                      = currentPreviewMask;
        committedCoordinates{currentImageIndex}                = currentPreviewCoordinates;
        committedSegmentationAreaMasks{currentImageIndex}      = currentSegmentationAreaMask;
        committedUsesCustomSegmentationArea(currentImageIndex) = currentUsesCustomSegmentationArea;
        isImageProcessed(currentImageIndex)                    = true;
        pointCounts(currentImageIndex)                         = size(currentPreviewCoordinates, 1);
        statusValues(currentImageIndex)                        = "Processed";

        % The Area column records whether a hand-drawn area was used.
        if currentUsesCustomSegmentationArea
            areaStatusValues(currentImageIndex) = "Custom";
        else
            areaStatusValues(currentImageIndex) = "Full";
        end

        % These settings become the starting point for the next unprocessed
        % image. The image is now saved, and any real change since the last
        % export is remembered for the close warning.
        lastCommittedParameters = currentParameters;
        currentImageHasUserEdits = false;
        hasUnexportedCommittedChanges = hasUnexportedCommittedChanges || resultChanged;

        % The table row and progress label show the new state.
        refreshCurrentTableRow();
        refreshProgressAndNavigation();
    end

    function loadCurrentImage()
        %LOADCURRENTIMAGE Restore saved parameters or inherit the latest settings.
        % A processed image comes back exactly as it was saved. A new image
        % starts from the most recently saved settings, which are usually a
        % good guess for the next frame of the same sequence.
        %
        % Inputs:
        %   None. The target is selected through currentImageIndex.
        %
        % Outputs:
        %   None. The helper updates controls, preview, table, and navigation.

        if isImageProcessed(currentImageIndex)
            % A processed image restores its own saved parameters and area.
            currentParameters                 = committedParameters(currentImageIndex);
            currentSegmentationAreaMask       = committedSegmentationAreaMasks{currentImageIndex};
            currentUsesCustomSegmentationArea = committedUsesCustomSegmentationArea(currentImageIndex);
        else
            % A new image inherits the latest settings and uses the full image.
            currentParameters                 = lastCommittedParameters;
            currentSegmentationAreaMask       = true(size(flatUltrasoundSequence(currentImageIndex).plane.image.'));
            currentUsesCustomSegmentationArea = false;
        end

        % Freshly loaded means not yet edited.
        currentImageHasUserEdits = false;

        % Everything on screen is then brought in line with the loaded state.
        writeControlsFromCurrentParameters();
        renderCurrentPreview();
        refreshSegmentationAreaControls();
        refreshCurrentTableRow();
        refreshProgressAndNavigation();
    end

    function writeControlsFromCurrentParameters()
        %WRITECONTROLSFROMCURRENTPARAMETERS Synchronize all visible controls.
        % Navigation, reset, and batch processing replace the whole parameter
        % set at once, so every slider and field has to be updated together.
        %
        % Inputs:
        %   None. Values are read from currentParameters.
        %
        % Outputs:
        %   None. The helper writes values to sliders and numeric fields.

        % Each parameter is written to its slider and its field.
        brightnessSlider.Value    = currentParameters.brightness;
        brightnessField.Value     = currentParameters.brightness;
        contrastSlider.Value      = currentParameters.contrast;
        contrastField.Value       = currentParameters.contrast;
        thresholdSlider.Value     = currentParameters.threshold;
        thresholdField.Value      = currentParameters.threshold;
        openingRadiusSlider.Value = currentParameters.openingRadius;
        openingRadiusField.Value  = currentParameters.openingRadius;
        closingRadiusSlider.Value = currentParameters.closingRadius;
        closingRadiusField.Value  = currentParameters.closingRadius;
        minimumAreaSlider.Value   = currentParameters.minimumRegionArea;
        minimumAreaField.Value    = currentParameters.minimumRegionArea;
    end

    function renderCurrentPreview()
        %RENDERCURRENTPREVIEW Apply the pipeline and redraw the selected image.
        % After every change, the pipeline runs again and the image is redrawn,
        % giving instant feedback. Nothing is saved here; saving happens only
        % when the user leaves the image or exports.
        %
        % Inputs:
        %   None. The helper reads the selected image and current parameters.
        %
        % Outputs:
        %   None. It updates preview arrays and graphics in imageAxes.

        % The pipeline runs on the full image, and the result is then clipped
        % to the current area. The outputs become the new live preview.
        currentPlane = flatUltrasoundSequence(currentImageIndex).plane;
        [currentPreviewImage, fullSegmentationMask, fullBoundaryCoordinates] = applyBoneSegmentationPipeline(currentPlane.image, currentParameters);
        [currentPreviewMask, currentPreviewCoordinates] = applySegmentationAreaMask(fullSegmentationMask, fullBoundaryCoordinates, currentSegmentationAreaMask);

        % To draw at physical size, the center of every pixel is placed in
        % millimeters. The half-pixel offset puts the outer image edges
        % exactly at 0 and at the width W and height H.
        numberOfRows             = size(currentPreviewImage, 1);
        numberOfColumns          = size(currentPreviewImage, 2);
        imageWidthMillimeters    = double(currentPlane.W);
        imageHeightMillimeters   = double(currentPlane.H);
        pixelWidthMillimeters    = imageWidthMillimeters / numberOfColumns;
        pixelHeightMillimeters   = imageHeightMillimeters / numberOfRows;
        columnCentersMillimeters = ((1:numberOfColumns) - 0.5) * pixelWidthMillimeters;
        rowCentersMillimeters    = ((1:numberOfRows) - 0.5) * pixelHeightMillimeters;

        % The old picture is cleared and the axes are switched back on (an
        % empty tab hides them). The image is drawn with fixed 0-255 color
        % limits, so brightness and contrast changes stay visible, and it
        % ignores mouse clicks so drawing an area is not blocked.
        cla(imageAxes);
        axis(imageAxes, 'on');
        imageHandle = imagesc(imageAxes, columnCentersMillimeters, rowCentersMillimeters, currentPreviewImage, [0, 255]);
        imageHandle.HitTest = 'off';
        imageHandle.PickableParts = 'none';

        % True proportions, the exact physical extent, and a gray colormap
        % make the image look like the ultrasound it came from. Hold keeps it
        % in place while the overlays are added.
        axis(imageAxes, 'image');
        xlim(imageAxes, [0, imageWidthMillimeters]);
        ylim(imageAxes, [0, imageHeightMillimeters]);
        colormap(imageAxes, gray(256));
        hold(imageAxes, 'on');

        % A custom area is outlined in cyan, separate from the red result
        % points. The single contour level 0.5 traces the edge of the 0/1
        % mask, and the outline also ignores mouse clicks.
        if currentUsesCustomSegmentationArea
            [~, areaContour] = contour(imageAxes, columnCentersMillimeters, rowCentersMillimeters, double(currentSegmentationAreaMask), [0.5, 0.5], ...
                'Color', [0.00, 0.75, 1.00], ...
                'LineWidth', 1.5);
            areaContour.Tag = 'bone_segmentation_area_boundary_overlay';
            areaContour.HitTest = 'off';
            areaContour.PickableParts = 'none';
        end

        % The bone boundary points are drawn last, so they stay visible on top
        % of bright echoes. They are stored as [row, column] pixels and are
        % converted to millimeters to match the image.
        if ~isempty(currentPreviewCoordinates)
            boundaryColumnsMillimeters = (currentPreviewCoordinates(:, 2) - 0.5) * pixelWidthMillimeters;
            boundaryRowsMillimeters    = (currentPreviewCoordinates(:, 1) - 0.5) * pixelHeightMillimeters;
            segmentationOverlay = plot(imageAxes, boundaryColumnsMillimeters, boundaryRowsMillimeters, 'r.', ...
                'MarkerSize', 7, ...
                'Tag', 'bone_segmentation_boundary_overlay');
            segmentationOverlay.HitTest = 'off';
            segmentationOverlay.PickableParts = 'none';
        end
        hold(imageAxes, 'off');

        % A two-line title says what is shown and where it sits in the
        % sequence. Each argument line fills one " | " part of the second line.
        titleFirstLine = sprintf('%s | Bone %s', char(string(currentPlane.snapshotName)), char(string(currentPlane.bone)));
        titleSecondLine = sprintf('Tab image %d of %d | Overall %d of %d | Source %g | Boundary points: %d', ...
            localIndexByState(currentImageIndex), numberOfImagesByGroup(activeGroupIndex), ...
            currentImageIndex, numberOfImages, ...
            double(flatUltrasoundSequence(currentImageIndex).sourceIndex), ...
            size(currentPreviewCoordinates, 1));
        title(imageAxes, {titleFirstLine, titleSecondLine}, 'Interpreter', 'none');

        % cla also removed the axis labels, so they are restored before the
        % screen is refreshed. limitrate keeps fast slider drags responsive.
        xlabel(imageAxes, 'Width (mm)');
        ylabel(imageAxes, 'Height (mm)');
        drawnow limitrate;
    end

    function refreshCurrentTableRow()
        %REFRESHCURRENTTABLEROW Update status, quality, and points for one image.
        % After every change, the current image's row shows its latest
        % status, quality, area, and point count. Only small values go into
        % the table; images and masks never do.
        %
        % Inputs:
        %   None. The helper reads the current processing and preview state.
        %
        % Outputs:
        %   None. It updates the owning group table and preserves selection.

        % The image's group and row tell which table and row to update.
        currentGroupIndex    = groupIndexByState(currentImageIndex);
        currentLocalIndex    = localIndexByState(currentImageIndex);
        currentSequenceTable = sequenceTables(currentGroupIndex);
        currentTableData     = currentSequenceTable.Data;

        % A saved image that was edited since shows "Modified" until the user
        % leaves it. A new image stays "Unprocessed" until then.
        if isImageProcessed(currentImageIndex) && currentImageHasUserEdits
            displayedStatus = "Modified";
        elseif isImageProcessed(currentImageIndex)
            displayedStatus = "Processed";
        else
            displayedStatus = "Unprocessed";
        end

        % A preview that opened automatically does not count as reviewed, so
        % a new image keeps the neutral None badge. A processed image shows
        % the quality of its live preview right away.
        if isImageProcessed(currentImageIndex)
            blobQualityValues(currentImageIndex) = classifySegmentationBlobQuality(currentPreviewMask);
        else
            blobQualityValues(currentImageIndex) = "None";
        end

        % The status and the area label are also stored in the flat arrays,
        % so later batch refreshes of the whole table stay correct.
        statusValues(currentImageIndex) = displayedStatus;
        if currentUsesCustomSegmentationArea
            displayedAreaStatus = "Custom";
        else
            displayedAreaStatus = "Full";
        end
        areaStatusValues(currentImageIndex) = displayedAreaStatus;

        % The new values are written into this image's row of its table.
        currentTableData.Status(currentLocalIndex)      = displayedStatus;
        currentTableData.BlobQuality(currentLocalIndex) = blobQualityValues(currentImageIndex);
        currentTableData.Area(currentLocalIndex)        = displayedAreaStatus;
        currentTableData.PointCount(currentLocalIndex)  = size(currentPreviewCoordinates, 1);
        currentSequenceTable.Data = currentTableData;

        % Replacing the table data can rebuild its display, so the quality
        % badges are reapplied first, and then the row is selected again.
        applyBlobQualityTableStyles(currentSequenceTable, blobQualityStyles);
        currentSequenceTable.Selection = currentLocalIndex;
    end

    function refreshAllGroupTables()
        %REFRESHALLGROUPTABLES Synchronize every table from flat result state.
        % A batch can change many images in several groups, so instead of
        % updating rows one by one, every table is rebuilt from the flat arrays.
        %
        % Inputs:
        %   None. Values come from the internal mappings and committed state.
        %
        % Outputs:
        %   None. Populated tables are refreshed and selections are restored.

        % Each group's table is handled in turn. Empty groups have no rows,
        % so they are skipped.
        for groupIndexToRefresh = 1:numberOfGroups
            currentStateIndices = stateIndicesByGroup{groupIndexToRefresh};
            if isempty(currentStateIndices)
                continue;
            end

            % The group's slice of the flat arrays replaces its table columns.
            currentSequenceTable = sequenceTables(groupIndexToRefresh);
            currentTableData = currentSequenceTable.Data;
            currentTableData.Status      = statusValues(currentStateIndices);
            currentTableData.BlobQuality = blobQualityValues(currentStateIndices);
            currentTableData.Area        = areaStatusValues(currentStateIndices);
            currentTableData.PointCount  = pointCounts(currentStateIndices);
            currentSequenceTable.Data = currentTableData;

            % Rows may have moved between quality levels, so the badges are
            % rebuilt for the whole table.
            applyBlobQualityTableStyles(currentSequenceTable, blobQualityStyles);

            % The row the user last visited in this group is selected again.
            % Data rows are used, not on-screen positions, so sorting does not
            % move the selection to the wrong image.
            selectedLocalIndex = lastSelectedLocalIndexByGroup(groupIndexToRefresh);
            if selectedLocalIndex >= 1 && selectedLocalIndex <= numel(currentStateIndices)
                currentSequenceTable.Selection = selectedLocalIndex;
            end
        end
    end

    function refreshProgressAndNavigation()
        %REFRESHPROGRESSANDNAVIGATION Update labels and boundary button states.
        % The status label tells the user where they are and how much is
        % done, and the Previous/Next buttons switch off at the two ends of
        % the sequence.
        %
        % Inputs:
        %   None. Values come from currentImageIndex and isImageProcessed.
        %
        % Outputs:
        %   None. It updates labels and button Enable properties.

        % An empty tab has no position to show, so the label shows overall
        % progress only and both navigation buttons are off.
        if ~hasActiveImage
            workflowStatusLabel.Text = sprintf('%s: no images  |  Processed: %d / %d', ...
                char(string(ultrasoundSequence(activeGroupIndex).name)), ...
                nnz(isImageProcessed), numberOfImages);
            previousButton.Enable = 'off';
            nextButton.Enable = 'off';
            return;
        end

        % Otherwise the label shows the position in the tab, the position in
        % the whole sequence, and how many images are processed. Each argument
        % line fills one part of the label text.
        currentLocalIndex = localIndexByState(currentImageIndex);
        workflowStatusLabel.Text = sprintf('%s: %d/%d  |  Overall: %d/%d  |  Processed: %d/%d', ...
            char(string(ultrasoundSequence(activeGroupIndex).name)), ...
            currentLocalIndex, numberOfImagesByGroup(activeGroupIndex), ...
            currentImageIndex, numberOfImages, ...
            nnz(isImageProcessed), numberOfImages);

        % Previous is only available after the first image.
        if currentImageIndex > 1
            previousButton.Enable = 'on';
        else
            previousButton.Enable = 'off';
        end

        % Next is only available before the last image.
        if currentImageIndex < numberOfImages
            nextButton.Enable = 'on';
        else
            nextButton.Enable = 'off';
        end
    end

    function handleExport(~, ~)
        %HANDLEEXPORT Commit the preview and save all sequence result records.
        % Every image gets a record in the export, in acquisition order.
        % Unprocessed images are included and clearly marked, so later code
        % can tell missing work from an empty result.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. It writes a selected MAT-file and updates export state.

        % Exporting needs an open image and no running operation.
        if ~hasActiveImage || isDrawingSegmentationArea || isApplyingParameters
            return;
        end

        % What the user sees on screen right now should be in the file, so the
        % current preview is saved first.
        commitCurrentImage();

        % Unprocessed images are allowed, but the user is warned and can still
        % cancel and finish them first.
        numberUnprocessed = nnz(~isImageProcessed);
        if numberUnprocessed > 0
            confirmationMessage = sprintf('%d image(s) are still unprocessed. They will be included with empty coordinates and status "unprocessed".', numberUnprocessed);
            confirmation = uiconfirm(segmentationFigure, confirmationMessage, 'Export incomplete segmentation', ...
                'Options', {'Export all', 'Cancel'}, ...
                'DefaultOption', 1, ...
                'CancelOption', 2, ...
                'Icon', 'warning');
            if strcmp(confirmation, 'Cancel')
                return;
            end
        end

        % A timestamped file name in the configured output directory is
        % suggested, so repeated exports never overwrite each other by default.
        exportTimestamp = char(datetime('now', 'Format', 'yyyyMMdd_HHmmss'));
        defaultFileName = sprintf('boneSegmentation_%s.mat', exportTimestamp);
        defaultExportPath = fullfile(outputDirectory, defaultFileName);

        % The user picks the final location. If they cancel, uiputfile returns
        % 0 for both outputs and nothing is written.
        [selectedFileName, selectedDirectory] = uiputfile({'*.mat', 'MAT-files (*.mat)'}, 'Export bone segmentation results', defaultExportPath);
        if isequal(selectedFileName, 0) || isequal(selectedDirectory, 0)
            return;
        end

        % The results are packaged in the same group structure as the input,
        % so a sourceIndex that repeats across directories stays unambiguous.
        % This also fills the function's second output.
        segmentationResults = buildSegmentationResults();

        % A short provenance record travels with the results, telling later
        % steps where the data came from and how many frames it covers.
        segmentationMetadata = struct( ...
            'createdAt', char(datetime('now')), ...
            'sourceUltrasoundFile', char(string(sourceUltrasoundFile)), ...
            'sourceVariable', 'validSnapshots', ...
            'numberOfFrames', numberOfImages);
        outputFilePath = fullfile(selectedDirectory, selectedFileName);

        % The file is written in v7.3 format, which supports large variables.
        % If saving fails, the user is told and the work stays marked as
        % unexported.
        try
            save(outputFilePath, 'segmentationResults', 'segmentationMetadata', '-v7.3');
        catch saveError
            alertMessage = sprintf('Could not export segmentation results:\n\n%s', saveError.message);
            uialert(segmentationFigure, alertMessage, 'Export failed', 'Icon', 'error');
            return;
        end

        % The save worked, so nothing is unexported any more, and the user is
        % told where the file went.
        hasUnexportedCommittedChanges = false;
        alertMessage = sprintf('Exported %d image record(s).\n\nSaved to:\n%s', numberOfImages, outputFilePath);
        uialert(segmentationFigure, alertMessage, 'Export complete', 'Icon', 'success');

        % A two-output caller has been waiting in uiwait. Now that complete
        % results exist, it is released, and only once.
        if shouldWaitForSegmentationResults
            shouldWaitForSegmentationResults = false;
            uiresume(segmentationFigure);
        end
    end

    function builtResults = buildSegmentationResults()
        %BUILDSEGMENTATIONRESULTS Package results under source-directory groups.
        % The export mirrors the input structure: one group per source
        % directory, each with one record per image. Empty input groups appear
        % as empty output groups, so the two always line up.
        %
        % Inputs:
        %   None. Data is read from the nested committed state.
        %
        % Output:
        %   builtResults : Group struct array with name, bone, path, and data.
        %                  Each data array aligns with its ultrasound input group.

        % A template record defines the fields of every exported image, with
        % "unprocessed" defaults that are overwritten where real results exist.
        resultTemplate = struct( ...
            'sequencePosition', [], ...
            'sourceIndex', [], ...
            'pixelCoordinates', zeros(0, 2), ...
            'segmentationMask', false(0, 0), ...
            'segmentationAreaMask', true(0, 0), ...
            'usesCustomSegmentationArea', false, ...
            'processingParameters', defaultParameters, ...
            'status', 'unprocessed');

        % A group template holds an empty list of such records, and one copy
        % is made per input group.
        emptyResultData = repmat(resultTemplate, 1, 0);
        resultGroupTemplate = struct( ...
            'name', '', ...
            'bone', 'U', ...
            'path', '', ...
            'data', emptyResultData);
        builtResults = repmat(resultGroupTemplate, 1, numberOfGroups);

        % Each output group is now filled from its input group.
        for resultGroupIndex = 1:numberOfGroups
            % The group's identity is copied from the input, and one record
            % slot is prepared for each of its images.
            builtResults(resultGroupIndex).name = ultrasoundSequence(resultGroupIndex).name;
            builtResults(resultGroupIndex).bone = ultrasoundSequence(resultGroupIndex).bone;
            builtResults(resultGroupIndex).path = ultrasoundSequence(resultGroupIndex).path;
            currentStateIndices = stateIndicesByGroup{resultGroupIndex};
            currentGroupResults = repmat(resultTemplate, 1, numel(currentStateIndices));

            % Every image gets its record, in the same order as the input.
            for localResultIndex = 1:numel(currentStateIndices)
                % Every record carries its position, its sourceIndex, and the
                % parameters it was (or would be) processed with.
                resultStateIndex = currentStateIndices(localResultIndex);
                displayedImageSize = size(flatUltrasoundSequence(resultStateIndex).plane.image.');
                currentGroupResults(localResultIndex).sequencePosition     = localResultIndex;
                currentGroupResults(localResultIndex).sourceIndex          = ultrasoundSequence(resultGroupIndex).data(localResultIndex).sourceIndex;
                currentGroupResults(localResultIndex).processingParameters = committedParameters(resultStateIndex);

                if isImageProcessed(resultStateIndex)
                    % A processed image exports its saved result unchanged.
                    currentGroupResults(localResultIndex).pixelCoordinates           = committedCoordinates{resultStateIndex};
                    currentGroupResults(localResultIndex).segmentationMask           = committedMasks{resultStateIndex};
                    currentGroupResults(localResultIndex).segmentationAreaMask       = committedSegmentationAreaMasks{resultStateIndex};
                    currentGroupResults(localResultIndex).usesCustomSegmentationArea = committedUsesCustomSegmentationArea(resultStateIndex);
                    currentGroupResults(localResultIndex).status                     = 'processed';
                else
                    % An unprocessed image still gets masks of the correct
                    % size, so later code can rely on the shapes, while its
                    % status says the result was never accepted.
                    currentGroupResults(localResultIndex).pixelCoordinates           = zeros(0, 2);
                    currentGroupResults(localResultIndex).segmentationMask           = false(displayedImageSize);
                    currentGroupResults(localResultIndex).segmentationAreaMask       = true(displayedImageSize);
                    currentGroupResults(localResultIndex).usesCustomSegmentationArea = false;
                    currentGroupResults(localResultIndex).status                     = 'unprocessed';
                end
            end

            % The finished records are attached to their group.
            builtResults(resultGroupIndex).data = currentGroupResults;
        end
    end

    function handleCloseRequest(sourceFigure, ~)
        %HANDLECLOSEREQUEST Warn before discarding work not included in an export.
        % A long review session should not be lost by one click on the close
        % button. A tool with nothing unsaved closes immediately.
        %
        % Inputs:
        %   sourceFigure : uifigure requesting deletion.
        %   ~            : Unused close event supplied by MATLAB.
        %
        % Outputs:
        %   None. The callback either keeps the UI open or deletes it.

        % While an outline is being drawn, the axes must stay alive until
        % drawfreehand returns, so closing is refused for now.
        if isDrawingSegmentationArea
            uialert(sourceFigure, 'Finish or cancel the freehand area before closing the tool.', 'Area drawing in progress', 'Icon', 'warning');
            return;
        end

        % A running batch is not interrupted either; the user waits for it.
        if isApplyingParameters
            uialert(sourceFigure, 'Wait for the parameter update to finish.', 'Applying parameters', 'Icon', 'warning');
            return;
        end

        % If there is work that was never exported, the user must confirm
        % that it may be thrown away. Cancel keeps the window open.
        hasWorkToProtect = hasUnexportedCommittedChanges || currentImageHasUserEdits;
        if hasWorkToProtect
            confirmation = uiconfirm(sourceFigure, 'Some segmentation work has not been exported. Closing now will discard those changes.', 'Discard unexported changes?', ...
                'Options', {'Discard changes', 'Cancel'}, ...
                'DefaultOption', 2, ...
                'CancelOption', 2, ...
                'Icon', 'warning');
            if strcmp(confirmation, 'Cancel')
                return;
            end
        end

        % A two-output caller still waiting is released with the empty result
        % prepared at the start, rather than a half-finished snapshot.
        if shouldWaitForSegmentationResults
            shouldWaitForSegmentationResults = false;
            uiresume(sourceFigure);
        end

        % Finally only this tool's window is deleted; other figures stay open.
        delete(sourceFigure);
    end
end


%% LOCAL FUNCTIONS
% Unlike the nested callbacks above, these are ordinary local functions.
% They only see their own inputs, which keeps validation and image
% processing easy to test and reason about on their own.

function validateBoneSegmentationInputs(ultrasoundSequence, outputDirectory)
%VALIDATEBONESEGMENTATIONINPUTS Check data required by the segmentation UI.
% The grouped input is checked from the outside in (groups, then records,
% then each plane and image) before any window or state is created, so each
% error points at the exact group and record that is wrong.
%
% Inputs:
%   ultrasoundSequence : Candidate source-directory group struct vector.
%   outputDirectory    : Candidate existing directory for export suggestions.
%
% Outputs:
%   None. The function returns silently for valid inputs and throws otherwise.

% The input must be a non-empty list of groups before anything inside it
% can be checked.
validateattributes(ultrasoundSequence, {'struct'}, {'vector', 'nonempty'}, mfilename, 'ultrasoundSequence');

% Every group needs the four grouped-input fields. An old flat sequence lacks
% them, so it is rejected here with a message that says why.
requiredGroupFields = {'name', 'bone', 'path', 'data'};
if ~all(isfield(ultrasoundSequence, requiredGroupFields))
    error('launchBoneSegmentationTools:MissingGroupFields', 'ultrasoundSequence must contain source-directory groups with name, bone, path, and data fields. Flat sequence input is unsupported.');
end

% The fields every record and plane must carry are listed once, and a
% running image count is started for the "at least one image" check.
requiredPlaneFields = {'image', 'nRows', 'nCols', 'W', 'H', 'bone', 'snapshotName'};
requiredDataFields  = {'sourceIndex', 'plane'};
totalImageCount = 0;

% Each group is now checked in turn.
for groupIndex = 1:numel(ultrasoundSequence)
    currentGroup = ultrasoundSequence(groupIndex);

    % The group's name, bone, and path become tab labels and output fields,
    % so each must be a single piece of text: a character row (or '') or
    % exactly one string.
    metadataValues = {currentGroup.name, currentGroup.bone, currentGroup.path};
    for metadataIndex = 1:numel(metadataValues)
        currentMetadata = metadataValues{metadataIndex};
        isCharText   = ischar(currentMetadata) && (isrow(currentMetadata) || isempty(currentMetadata));
        isStringText = isstring(currentMetadata) && isscalar(currentMetadata);
        isTextScalar = isCharText || isStringText;
        if ~isTextScalar
            error('launchBoneSegmentationTools:InvalidGroupMetadata', 'Group %d name, bone, and path must be text scalars.', groupIndex);
        end
    end

    % A tab cannot be labeled, nor a bone identified, by empty text.
    if strlength(string(currentGroup.name)) == 0 || strlength(string(currentGroup.bone)) == 0
        error('launchBoneSegmentationTools:EmptyGroupMetadata', 'Group %d name and bone must not be empty.', groupIndex);
    end

    % The group's records must form a struct vector. An empty group is
    % allowed and needs no further checks.
    currentGroupData = currentGroup.data;
    if ~isstruct(currentGroupData) || (~isempty(currentGroupData) && ~isvector(currentGroupData))
        error('launchBoneSegmentationTools:InvalidGroupData', 'ultrasoundSequence(%d).data must be a struct vector.', groupIndex);
    end
    if isempty(currentGroupData)
        continue;
    end

    % Every record needs its identity (sourceIndex) and its image (plane).
    if ~all(isfield(currentGroupData, requiredDataFields))
        error('launchBoneSegmentationTools:MissingDataFields', 'Every record in ultrasoundSequence(%d).data must contain sourceIndex and plane.', groupIndex);
    end

    % The group's images are counted, and its sourceIndex values are
    % collected so duplicates can be found after the record loop.
    totalImageCount = totalImageCount + numel(currentGroupData);
    groupSourceIndices = zeros(1, numel(currentGroupData));

    % Each record of the group is checked in turn.
    for localImageIndex = 1:numel(currentGroupData)
        % The sourceIndex identifies the record and appears in titles and the
        % export, so it must be one finite real number.
        currentRecord = currentGroupData(localImageIndex);
        sourceIndex = currentRecord.sourceIndex;
        if ~isnumeric(sourceIndex) || ~isscalar(sourceIndex) || ~isreal(sourceIndex) || ~isfinite(sourceIndex)
            error('launchBoneSegmentationTools:InvalidSourceIndex', 'sourceIndex at group %d, local position %d must be a finite numeric scalar.', groupIndex, localImageIndex);
        end
        groupSourceIndices(localImageIndex) = double(sourceIndex);

        % The plane must be a single struct with every field the window reads.
        currentPlane = currentRecord.plane;
        if ~isstruct(currentPlane) || ~isscalar(currentPlane) || ~all(isfield(currentPlane, requiredPlaneFields))
            error('launchBoneSegmentationTools:InvalidPlane', 'plane at group %d, local position %d must contain image, nRows, nCols, W, H, bone, and snapshotName fields.', groupIndex, localImageIndex);
        end

        % The plane's labels are compared with the group's below, and that
        % comparison would fail confusingly on a text array. So each label is
        % first checked to be a single piece of text.
        planeMetadataValues = {currentPlane.bone, currentPlane.snapshotName};
        for planeMetadataIndex = 1:numel(planeMetadataValues)
            currentPlaneMetadata = planeMetadataValues{planeMetadataIndex};
            isPlaneCharText   = ischar(currentPlaneMetadata) && (isrow(currentPlaneMetadata) || isempty(currentPlaneMetadata));
            isPlaneStringText = isstring(currentPlaneMetadata) && isscalar(currentPlaneMetadata);
            isPlaneTextScalar = isPlaneCharText || isPlaneStringText;
            if ~isPlaneTextScalar
                error('launchBoneSegmentationTools:InvalidPlaneMetadata', 'plane.bone and plane.snapshotName at group %d, local position %d must be text scalars.', groupIndex, localImageIndex);
            end
        end

        % A record must really belong to its group. Otherwise the export
        % would silently file an image under the wrong directory or bone.
        if string(currentPlane.bone) ~= string(currentGroup.bone) || string(currentPlane.snapshotName) ~= string(currentGroup.name)
            error('launchBoneSegmentationTools:PlaneGroupMetadataMismatch', 'plane metadata at group %d, local position %d does not match its owning source-directory group.', groupIndex, localImageIndex);
        end

        % The physical width W and height H scale the image axes in
        % millimeters, so both must be positive finite numbers. Line 1
        % checks W, line 2 checks H.
        if ~isnumeric(currentPlane.W) || ~isscalar(currentPlane.W) || ~isreal(currentPlane.W) || ~isfinite(currentPlane.W) || currentPlane.W <= 0 || ...
                ~isnumeric(currentPlane.H) || ~isscalar(currentPlane.H) || ~isreal(currentPlane.H) || ~isfinite(currentPlane.H) || currentPlane.H <= 0
            error('launchBoneSegmentationTools:InvalidPhysicalImageSize', 'plane.W and plane.H at group %d, local position %d must be positive finite numeric scalars in millimeters.', groupIndex, localImageIndex);
        end

        % The image is processed as uint8 later, so it must be a real, finite
        % 2D array whose values already lie between 0 and 255.
        currentImage = currentPlane.image;
        if ~isnumeric(currentImage) || ~ismatrix(currentImage) || isempty(currentImage) || ~isreal(currentImage) || ...
                any(~isfinite(double(currentImage(:)))) || ...
                any(double(currentImage(:)) < 0) || ...
                any(double(currentImage(:)) > 255)
            error('launchBoneSegmentationTools:InvalidImage', 'plane.image at group %d, local position %d must be a non-empty finite 2D numeric image from 0 through 255.', groupIndex, localImageIndex);
        end

        % Images are stored as [width, height] but shown transposed as
        % [rows, columns], so the stated nRows and nCols must match the
        % transposed size. Line 1 checks nRows, line 2 checks nCols.
        displayedImageSize = size(currentImage.');
        if ~isnumeric(currentPlane.nRows) || ~isscalar(currentPlane.nRows) || ~isfinite(currentPlane.nRows) || currentPlane.nRows ~= displayedImageSize(1) || ...
                ~isnumeric(currentPlane.nCols) || ~isscalar(currentPlane.nCols) || ~isfinite(currentPlane.nCols) || currentPlane.nCols ~= displayedImageSize(2)
            error('launchBoneSegmentationTools:ImageSizeMismatch', 'plane.nRows and plane.nCols at group %d, local position %d must match the size of plane.image transpose.', groupIndex, localImageIndex);
        end
    end

    % The same sourceIndex may appear in different directories, but within
    % one directory it must be unique, or the export could not tell two
    % records apart.
    if numel(unique(groupSourceIndices)) ~= numel(groupSourceIndices)
        error('launchBoneSegmentationTools:DuplicateGroupSourceIndex', 'ultrasoundSequence(%d).data contains duplicate sourceIndex values.', groupIndex);
    end
end

% With every group checked, at least one image must exist overall, since
% the window opens on the first image and derives its defaults from it.
if totalImageCount == 0
    error('launchBoneSegmentationTools:NoImages', 'At least one ultrasoundSequence group must contain image data.');
end

% Finally, the export dialog will start in the output directory, so it must
% exist now rather than fail when the user finally presses Export.
if isempty(outputDirectory) || ~isfolder(outputDirectory)
    error('launchBoneSegmentationTools:OutputDirectoryNotFound', 'The output directory does not exist: %s', outputDirectory);
end
end


function blobQualityLabel = classifySegmentationBlobQuality(segmentationMask)
%CLASSIFYSEGMENTATIONBLOBQUALITY Classify connected segmentation regions.
% A good bone segmentation is usually one connected region, so the number of
% separate blobs is a quick quality signal. The live preview, saved images,
% and batch processing all call this one function, so they always agree.
%
% Input:
%   segmentationMask : Logical 2D final segmentation mask after any custom
%                      segmentation-area mask has been applied.
%
% Output:
%   blobQualityLabel : String scalar containing No blobs, Good, Fair, or Bad.
%                      None is assigned by workflow state.

% Blobs are counted with 8-connectivity, the same rule the morphology and
% boundary steps use, so diagonal neighbors count as one region.
connectedComponents = bwconncomp(segmentationMask, 8);
numberOfBlobs = connectedComponents.NumObjects;

% The count maps to a label. Zero gets its own label because "found nothing"
% needs different action than "found too much".
if numberOfBlobs == 0
    blobQualityLabel = "No blobs";
elseif numberOfBlobs == 1
    blobQualityLabel = "Good";
elseif numberOfBlobs <= 5
    blobQualityLabel = "Fair";
else
    blobQualityLabel = "Bad";
end
end


function blobQualityStyles = createBlobQualityStyles()
%CREATEBLOBQUALITYSTYLES Build reusable soft table-cell badge styles.
% Each blob-quality level gets one table style: a pale background, a dark
% label color, and a small dot icon. The icons are drawn in code, so the
% tool needs no image files, and all tables share the same five styles.
%
% Inputs:
%   None.
%
% Output:
%   blobQualityStyles : Scalar struct whose fields contain the uistyle objects
%                       for None, No blobs, Bad, Fair, and Good.

% Pale backgrounds keep the badges readable without overpowering the row
% selection highlight or the image next to the table.
notCheckedBackground = [0.95, 0.95, 0.95];
noBlobsBackground    = [0.88, 0.88, 0.88];
urgentBackground     = [0.99, 0.91, 0.90];
checkBackground      = [1.00, 0.96, 0.80];
goodBackground       = [0.90, 0.96, 0.91];

% Each badge gets a dot icon: marker color, background color, and filled
% (true) or hollow (false). "Not checked" is the only hollow one, which sets
% it apart from the filled black "No blobs" dot.
notCheckedIcon = createBlobQualityDotIcon([0.55, 0.55, 0.55], notCheckedBackground, false);
noBlobsIcon    = createBlobQualityDotIcon([0.05, 0.05, 0.05], noBlobsBackground,    true);
urgentIcon     = createBlobQualityDotIcon([0.75, 0.18, 0.16], urgentBackground,     true);
checkIcon      = createBlobQualityDotIcon([0.78, 0.56, 0.04], checkBackground,      true);
goodIcon       = createBlobQualityDotIcon([0.18, 0.55, 0.28], goodBackground,       true);

% The five styles below differ only in colors and icon. The label text is
% centered in the cell and the dot sits at its left margin.
blobQualityStyles.notChecked = uistyle( ...
    'BackgroundColor', notCheckedBackground, ...
    'FontColor', [0.35, 0.35, 0.35], ...
    'FontWeight', 'bold', ...
    'HorizontalAlignment', 'center', ...
    'Icon', notCheckedIcon, ...
    'IconAlignment', 'leftmargin');
blobQualityStyles.noBlobs = uistyle( ...
    'BackgroundColor', noBlobsBackground, ...
    'FontColor', [0.08, 0.08, 0.08], ...
    'FontWeight', 'bold', ...
    'HorizontalAlignment', 'center', ...
    'Icon', noBlobsIcon, ...
    'IconAlignment', 'leftmargin');
blobQualityStyles.urgent = uistyle( ...
    'BackgroundColor', urgentBackground, ...
    'FontColor', [0.50, 0.10, 0.08], ...
    'FontWeight', 'bold', ...
    'HorizontalAlignment', 'center', ...
    'Icon', urgentIcon, ...
    'IconAlignment', 'leftmargin');
blobQualityStyles.check = uistyle( ...
    'BackgroundColor', checkBackground, ...
    'FontColor', [0.42, 0.30, 0.02], ...
    'FontWeight', 'bold', ...
    'HorizontalAlignment', 'center', ...
    'Icon', checkIcon, ...
    'IconAlignment', 'leftmargin');
blobQualityStyles.good = uistyle( ...
    'BackgroundColor', goodBackground, ...
    'FontColor', [0.10, 0.38, 0.18], ...
    'FontWeight', 'bold', ...
    'HorizontalAlignment', 'center', ...
    'Icon', goodIcon, ...
    'IconAlignment', 'leftmargin');
end


function iconImage = createBlobQualityDotIcon(markerColor, backgroundColor, isFilled)
%CREATEBLOBQUALITYDOTICON Draw a small filled or hollow quality marker.
% Table styles accept an in-memory RGB image as an icon, so the dot is drawn
% directly into an 11-by-11 array. Its corners match the cell background,
% so only the dot itself is visible.
%
% Inputs:
%   markerColor     : 1-by-3 RGB color used for the marker pixels.
%   backgroundColor : 1-by-3 RGB color matching the table-cell background.
%   isFilled        : Logical scalar selecting a filled dot when true or a
%                     hollow ring when false.
%
% Output:
%   iconImage : 11-by-11-by-3 double truecolor image in the range 0 through 1.

% The icon starts as a square filled with the background color, so it blends
% into the styled cell.
iconSize = 11;
iconImage = repmat(reshape(backgroundColor, 1, 1, 3), iconSize, iconSize, 1);

% Every pixel's distance from the center decides whether it belongs to the
% dot. A filled dot takes every pixel within the radius; a hollow ring only
% takes the pixels in a thin band.
iconCenter = (iconSize + 1) / 2;
[columnGrid, rowGrid] = meshgrid(1:iconSize, 1:iconSize);
distanceFromCenter = hypot(rowGrid - iconCenter, columnGrid - iconCenter);
if isFilled
    markerMask = distanceFromCenter <= 3.5;
else
    markerMask = distanceFromCenter >= 2.5 & distanceFromCenter <= 3.5;
end

% The marker color is then painted into the dot pixels, one RGB channel at
% a time.
for colorChannel = 1:3
    currentChannel = iconImage(:, :, colorChannel);
    currentChannel(markerMask) = markerColor(colorChannel);
    iconImage(:, :, colorChannel) = currentChannel;
end
end


function applyBlobQualityTableStyles(sequenceTable, blobQualityStyles)
%APPLYBLOBQUALITYTABLESTYLES Style each blob-quality table cell by its state.
% Whenever a table's data changes, rows may move between quality levels, so
% the badge styles are rebuilt from scratch to match the current values.
%
% Inputs:
%   sequenceTable     : MATLAB uitable containing a BlobQuality data variable.
%   blobQualityStyles : Struct of reusable styles returned by
%                       createBlobQualityStyles.
%
% Outputs:
%   None. Existing table styles are replaced with current quality-cell styles.

% The table only ever carries quality styles, so removing all of them is a
% clean way to drop badges that point at outdated rows.
removeStyle(sequenceTable);

% An empty group's table has the right columns but no cells to style.
currentTableData = sequenceTable.Data;
if height(currentTableData) == 0
    return;
end

% The quality column is found by name rather than by number, so styling
% keeps working if columns are rearranged later. qualityLabels and
% stylesInLabelOrder are matched by position.
qualityColumnIndex = find(strcmp(currentTableData.Properties.VariableNames, 'BlobQuality'), 1);
qualityLabels = ["None", "No blobs", "Bad", "Fair", "Good"];
stylesInLabelOrder = { ...
    blobQualityStyles.notChecked, ...
    blobQualityStyles.noBlobs, ...
    blobQualityStyles.urgent, ...
    blobQualityStyles.check, ...
    blobQualityStyles.good};
displayedQualityValues = string(currentTableData.BlobQuality);

% One style is added per quality level, covering all of that level's cells
% at once. This keeps refreshes fast even for hundreds of images.
for qualityIndex = 1:numel(qualityLabels)
    % Levels that no row currently has are skipped.
    matchingRows = find(displayedQualityValues == qualityLabels(qualityIndex));
    if isempty(matchingRows)
        continue;
    end

    % Each target cell is a [row, column] pair in the quality column.
    matchingCells = [matchingRows, repmat(qualityColumnIndex, numel(matchingRows), 1)];
    addStyle(sequenceTable, stylesInLabelOrder{qualityIndex}, 'cell', matchingCells);
end
end


function parameters = createDefaultProcessingParameters(storedImage)
%CREATEDEFAULTPROCESSINGPARAMETERS Build neutral defaults for one image.
% Startup and the Reset button share these defaults. Brightness, contrast,
% and morphology start neutral, and the threshold is fitted to the image
% with Otsu's method. Hole filling is always on and is recorded for clarity.
%
% Input:
%   storedImage : Numeric ultrasound packet stored as [width, height].
%
% Output:
%   parameters  : Scalar struct containing every processing control value.

% Every control gets its neutral value. The threshold of 0 is only a
% placeholder that is replaced just below.
parameters = struct( ...
    'brightness', 0, ...
    'contrast', 1, ...
    'threshold', 0, ...
    'openingRadius', 0, ...
    'closingRadius', 0, ...
    'fillHoles', true, ...
    'minimumRegionArea', 25);

% The threshold is computed on the image exactly as the pipeline will see
% it: transposed into display orientation, with the neutral adjustments.
displayedImage = storedImage.';
preprocessedImage = applyBrightnessAndContrast(displayedImage, parameters.brightness, parameters.contrast);
parameters.threshold = calculateAutomaticThreshold(preprocessedImage);
end


function [preprocessedImage, segmentationMask, pixelCoordinates] = applyBoneSegmentationPipeline(storedImage, parameters)
%APPLYBONESEGMENTATIONPIPELINE Run the complete mock-up image pipeline.
% One stored image goes in. It is adjusted, thresholded, and cleaned with
% morphology, and the boundary of the final mask comes out as the pixel
% coordinates used for preview and export.
%
% Inputs:
%   storedImage : Numeric ultrasound packet stored as [width, height].
%   parameters  : Scalar struct containing preprocessing, thresholding, and
%                 post-processing control values.
%
% Outputs:
%   preprocessedImage : Transposed uint8 image after brightness and contrast.
%   segmentationMask  : Final logical foreground mask after post-processing.
%   pixelCoordinates  : N-by-2 [row, column] coordinates of the mask boundary.

% The stored [width, height] image is transposed once, so every later step
% works in MATLAB's usual [row, column] image layout. Brightness and
% contrast are then applied.
displayedImage = storedImage.';
preprocessedImage = applyBrightnessAndContrast(displayedImage, parameters.brightness, parameters.contrast);

% With the intensities adjusted, every pixel at or above the threshold
% becomes foreground.
segmentationMask = preprocessedImage >= parameters.threshold;

% The raw mask is cleaned in a fixed order: opening first removes small
% specks, then closing joins nearby pieces. A radius of 0 skips the step.
if parameters.openingRadius > 0
    openingElement = strel('disk', parameters.openingRadius, 0);
    segmentationMask = imopen(segmentationMask, openingElement);
end
if parameters.closingRadius > 0
    closingElement = strel('disk', parameters.closingRadius, 0);
    segmentationMask = imclose(segmentationMask, closingElement);
end

% Holes inside a region are always filled, before small regions are
% removed, so a ring-shaped echo counts as one solid region.
segmentationMask = imfill(segmentationMask, 'holes');

% Any region still smaller than the minimum area is noise and is dropped.
% A minimum of 0 means "keep everything".
if parameters.minimumRegionArea > 0
    segmentationMask = bwareaopen(segmentationMask, parameters.minimumRegionArea, 8);
end

% Finally the outline of the cleaned mask is extracted. These boundary
% pixels, as [row, column] pairs, are the result the downstream steps use.
boundaryMask = bwperim(segmentationMask, 8);
[boundaryRows, boundaryColumns] = find(boundaryMask);
pixelCoordinates = [boundaryRows, boundaryColumns];
end


function preprocessedImage = applyBrightnessAndContrast(displayedImage, brightness, contrast)
%APPLYBRIGHTNESSANDCONTRAST Adjust uint8-like ultrasound intensities.
% Contrast scales intensities around mid-gray (127.5) and brightness shifts
% them. The result is clamped so display and threshold stay within 0-255.
%
% Inputs:
%   displayedImage : Correctly oriented numeric ultrasound image.
%   brightness     : Additive intensity offset.
%   contrast       : Multiplicative scale applied around intensity 127.5.
%
% Output:
%   preprocessedImage : Rounded and clamped uint8 adjusted image.

% Scaling around mid-gray keeps a contrast change from also making the
% image brighter or darker overall. The brightness shift comes afterwards.
adjustedImage = (double(displayedImage) - 127.5) .* double(contrast) + 127.5 + double(brightness);

% The values are rounded and clamped to 0-255 before converting, so they
% fit the uint8 range that thresholding and display expect.
adjustedImage = min(max(round(adjustedImage), 0), 255);
preprocessedImage = uint8(adjustedImage);
end


function threshold = calculateAutomaticThreshold(preprocessedImage)
%CALCULATEAUTOMATICTHRESHOLD Calculate an integer Otsu threshold.
% MATLAB's graythresh returns Otsu's threshold as a fraction between 0 and
% 1. It is converted here to the 0-255 units of the threshold slider.
%
% Input:
%   preprocessedImage : Uint8 image after brightness and contrast adjustment.
%
% Output:
%   threshold         : Integer scalar from 0 through 255.

% The fraction is scaled and rounded to a whole intensity step, then
% clamped so it always fits the slider's 0-255 range.
threshold = round(255 * graythresh(preprocessedImage));
threshold = min(max(threshold, 0), 255);
end
