function reviewFigure = createBoneSurfaceReviewGUI(surfaceResults, segmentationResults, ultrasoundSequence, extractionOptions, configurationFilePath, extractionMetadata, outputDirectory)
%CREATEBONESURFACEREVIEWGUI Open an interactive bone-surface review window.
% After the bone surfaces have been extracted, this window lets a reviewer
% check them image by image. Each source directory gets its own sortable
% table tab; clicking a row draws that image with its segmentation and
% extracted surface on top. The right-hand column lists the JSON settings
% that produced the result (read only), and an Export button saves the
% reviewed result once the reviewer is satisfied.
%
% Inputs:
%   surfaceResults        : Grouped extracted surface result struct vector.
%   segmentationResults   : Matching grouped segmentation result struct vector.
%   ultrasoundSequence    : Grouped source images matched within each group.
%   extractionOptions     : Scalar struct decoded from the extraction JSON.
%   configurationFilePath : Path of the JSON file shown in the GUI.
%   extractionMetadata    : Scalar provenance struct saved with surfaceResults.
%   outputDirectory       : Existing directory initially shown by the optional
%                           MAT-file export dialog.
%
% Outputs:
%   reviewFigure          : Handle to the non-blocking review uifigure.
%
% How the file reads, top to bottom:
%   1. The three grouped inputs are matched up and copied into flat arrays,
%      one slot per result, and the remaining inputs are checked.
%   2. One small results table is prepared for every source directory.
%   3. The window is built in three columns: tables | image | parameters.
%   4. The first result is shown and the navigation callbacks are attached.
%   5. Nested functions follow. They are the callbacks, and they share every
%      variable defined above, which is how the window remembers its state.
%   6. Ordinary local functions close the file: input matching and
%      validation, the drawing helpers, and the parameter-panel builders.

% The three inputs arrive grouped by source directory, possibly in different
% group orders. They are matched once here and copied into three flat arrays
% in the same order, so result i in one array belongs with result i in the
% others. stateIndicesByGroup{g} then lists the flat indices of group g.
[flatSurfaceResults, flatSegmentationResults, flatUltrasoundSequence, groupMetadata, stateIndicesByGroup] = normalizeGroupedReviewInputs(surfaceResults, segmentationResults, ultrasoundSequence);
numberOfGroups          = numel(groupMetadata);
numberOfResultsByGroup  = cellfun(@numel, stateIndicesByGroup);
numberOfResults         = sum(numberOfResultsByGroup);
firstNonemptyGroupIndex = find(numberOfResultsByGroup > 0, 1);

% The remaining inputs are checked before any window exists, so a mistake
% produces a clear error instead of a half-built figure.
if ~isstruct(extractionOptions) || ~isscalar(extractionOptions)
    error('createBoneSurfaceReviewGUI:InvalidOptions', 'extractionOptions must be a scalar struct decoded from JSON.');
end
if ~(ischar(configurationFilePath) || (isstring(configurationFilePath) && isscalar(configurationFilePath)))
    error('createBoneSurfaceReviewGUI:InvalidConfigurationPath', 'configurationFilePath must be a character vector or string scalar.');
end
if ~isstruct(extractionMetadata) || ~isscalar(extractionMetadata)
    error('createBoneSurfaceReviewGUI:InvalidExtractionMetadata', 'extractionMetadata must be a scalar provenance struct.');
end
if ~(ischar(outputDirectory) || (isstring(outputDirectory) && isscalar(outputDirectory)))
    error('createBoneSurfaceReviewGUI:InvalidOutputDirectory', 'outputDirectory must be a character vector or string scalar.');
end

% The export dialog will open in the output directory, so it is turned into
% one plain character path and must already exist.
outputDirectory = char(string(outputDirectory));
if ~isfolder(outputDirectory)
    error('createBoneSurfaceReviewGUI:OutputDirectoryNotFound', 'The surface export directory was not found: %s', outputDirectory);
end

% With the inputs trusted, each source directory gets its own results table.
% LocalResultIndex is the row's position inside its group; it stays attached
% to the row when the user sorts, and leads back to the flat result.
reviewTableDataByGroup = cell(1, numberOfGroups);
for groupIndex = 1:numberOfGroups
    % The group's flat indices tell which results belong in this table.
    groupStateIndices    = stateIndicesByGroup{groupIndex};
    numberOfGroupResults = numel(groupStateIndices);
    localResultIndices   = (1:numberOfGroupResults).';

    if numberOfGroupResults > 0
        % A populated group reads each table column straight from its
        % surface records.
        groupSurfaceResults   = flatSurfaceResults(groupStateIndices);
        sequencePositions     = [groupSurfaceResults.sequencePosition].';
        sourceIndices         = [groupSurfaceResults.sourceIndex].';
        statusValues          = string({groupSurfaceResults.status}).';
        segmentCounts         = [groupSurfaceResults.numberOfSegments].';
        observedLengthsMm     = [groupSurfaceResults.observedLengthMm].';
        interpolatedLengthsMm = [groupSurfaceResults.interpolatedLengthMm].';
        meanConfidences       = [groupSurfaceResults.meanConfidence].';
    else
        % An empty group still needs columns of the right type, just with
        % zero rows, so its table has the same layout as the others.
        sequencePositions     = zeros(0, 1);
        sourceIndices         = zeros(0, 1);
        statusValues          = strings(0, 1);
        segmentCounts         = zeros(0, 1);
        observedLengthsMm     = zeros(0, 1);
        interpolatedLengthsMm = zeros(0, 1);
        meanConfidences       = zeros(0, 1);
    end

    % The columns are combined into the group's table.
    reviewTableDataByGroup{groupIndex} = table( ...
        localResultIndices, sequencePositions, sourceIndices, statusValues, segmentCounts, observedLengthsMm, interpolatedLengthsMm, meanConfidences, ...
        'VariableNames', {'LocalResultIndex', 'SequencePosition', 'SourceIndex', 'Status', 'Segments', 'ObservedLengthMm', 'InterpolatedLengthMm', 'MeanConfidence'});
end

% The JSON settings are nested several levels deep. Flattening them into one
% table (group, name, value, description) gives the parameter column a simple
% list to display, while keeping each setting's algorithm stage.
parameterDisplayData = buildProcessingParameterDisplayData(extractionOptions);

%% CREATE THE THREE-COLUMN REVIEW INTERFACE
% Every UI constructor below has the same shape: the parent (and any fixed
% type argument) on the first line, then one 'Name', value pair per line.

% Everything is in place, so the window itself is created, wide enough to
% show the tables, the image, and the parameters at once.
reviewFigure = uifigure( ...
    'Name', 'Bone Surface Extraction Review', ...
    'Position', [20, 60, 1880, 900], ...
    'Tag', 'bone_surface_review_gui');

% A three-column grid splits the window. The image gets the widest column,
% and the parameter column stays narrow because its descriptions wrap.
mainGrid = uigridlayout(reviewFigure, [1, 3], ...
    'ColumnWidth', {'1x', '1.55x', '0.72x'}, ...
    'Padding', [10, 10, 10, 10], ...
    'ColumnSpacing', 10);

% The left column is a titled panel that will hold the result tables.
dataPanel = uipanel(mainGrid, ...
    'Title', 'Data Tables by Source Directory', ...
    'Tag', 'bone_surface_review_data_panel');
dataPanel.Layout.Row    = 1;
dataPanel.Layout.Column = 1;
dataGrid = uigridlayout(dataPanel, [1, 1], 'Padding', [5, 5, 5, 5]);

% Inside it, a tab group holds one tab per source directory. The tab and
% table handles are preallocated so the loop below can fill them by group.
resultsTabGroup = uitabgroup(dataGrid, 'Tag', 'bone_surface_review_tab_group');
resultTabs      = gobjects(1, numberOfGroups);
resultsTables   = gobjects(1, numberOfGroups);

% Now each source directory receives its tab and table.
for groupIndex = 1:numberOfGroups
    % The tab shows the directory name, and its UserData stores the group
    % index, so callbacks can tell which group a tab belongs to without
    % reading its visible title.
    resultTabs(groupIndex) = uitab(resultsTabGroup, ...
        'Title', char(string(groupMetadata(groupIndex).name)), ...
        'Tag', sprintf('bone_surface_review_tab_%d', groupIndex));
    resultTabs(groupIndex).UserData = groupIndex;

    % A one-cell grid makes the table fill its tab when the window resizes.
    % The table is read-only, sortable, and selects one whole row at a time.
    tabGrid = uigridlayout(resultTabs(groupIndex), [1, 1], 'Padding', [0, 0, 0, 0]);
    currentTableData = reviewTableDataByGroup{groupIndex};
    resultsTables(groupIndex) = uitable(tabGrid, ...
        'Data', currentTableData, ...
        'ColumnName', {'#', 'Sequence', 'Source', 'Status', 'Segments', 'Observed mm', 'Filled mm', 'Confidence'}, ...
        'ColumnWidth', {40, 60, 55, 100, 60, 78, 70, 78}, ...
        'ColumnEditable', false(1, width(currentTableData)), ...
        'ColumnSortable', true(1, width(currentTableData)), ...
        'SelectionType', 'row', ...
        'Multiselect', 'off', ...
        'Tag', sprintf('bone_surface_review_data_table_%d', groupIndex));
    resultsTables(groupIndex).UserData = groupIndex;

    % An empty group keeps its tab, so the reviewer sees the directory
    % exists, but its table is disabled because there is nothing to select.
    if numberOfResultsByGroup(groupIndex) == 0
        resultsTables(groupIndex).Enable = 'off';
    end
end

% The middle column holds one axes that is reused for every result, which is
% far cheaper than creating new graphics each time a row is clicked. A small
% second row below the axes is kept for the normals checkbox.
imagePanel = uipanel(mainGrid, ...
    'Title', 'Ultrasound Image (Segmentation and Surface)', ...
    'Tag', 'bone_surface_review_image_panel');
imagePanel.Layout.Row    = 1;
imagePanel.Layout.Column = 2;
imageGrid = uigridlayout(imagePanel, [2, 1], ...
    'RowHeight', {'1x', 26}, ...
    'Padding', [5, 5, 5, 5], ...
    'RowSpacing', 2);

% The axes take the large top row of that grid.
imageAxes = uiaxes(imageGrid, 'Tag', 'bone_surface_review_image_axes');
imageAxes.Layout.Row    = 1;
imageAxes.Layout.Column = 1;

% The image and every overlay are placed in millimetres (from plane.W and
% plane.H), so the axes are labelled in millimetres and use a gray colormap
% like the original ultrasound.
xlabel(imageAxes, 'Image width (mm)');
ylabel(imageAxes, 'Image height (mm)');
box(imageAxes, 'on');
colormap(imageAxes, gray(256));

% Normal arrows help judge the surface orientation but can hide faint image
% detail, so a checkbox under the image lets the reviewer hide them. They
% start visible, and hiding them never changes the result itself.
showNormalsCheckbox = uicheckbox(imageGrid, ...
    'Text', 'Show probe-facing normals', ...
    'Value', true, ...
    'Tag', 'bone_surface_review_show_normals_checkbox', ...
    'ValueChangedFcn', @handleNormalVisibility);
showNormalsCheckbox.Layout.Row    = 2;
showNormalsCheckbox.Layout.Column = 1;

% The right column shows exactly the JSON settings behind this result. Its
% panel is split into a tall area for the parameters and a short row for
% the export button.
parameterPanel = uipanel(mainGrid, ...
    'Title', 'Processing Parameters (Read Only)', ...
    'Tag', 'bone_surface_review_parameter_panel');
parameterPanel.Layout.Row    = 1;
parameterPanel.Layout.Column = 3;
parameterGrid = uigridlayout(parameterPanel, [2, 1], ...
    'RowHeight', {'1x', 38}, ...
    'Padding', [5, 5, 5, 5], ...
    'RowSpacing', 5);

% The parameter list can be longer than the window, so it lives in a
% scrollable panel. AutoResizeChildren is off because the content panel
% inside it is sized by hand (see resizeParameterContent).
parameterScrollPanel = uipanel(parameterGrid, ...
    'BorderType', 'none', ...
    'Scrollable', 'on', ...
    'AutoResizeChildren', 'off', ...
    'Tag', 'bone_surface_review_parameter_scroll_panel');
parameterScrollPanel.Layout.Row    = 1;
parameterScrollPanel.Layout.Column = 1;

% The export button sits below the scroll area, so it stays visible however
% far the reviewer scrolls through the parameters.
exportButton = uibutton(parameterGrid, 'push', ...
    'Text', 'Export Surface Results', ...
    'Tag', 'bone_surface_review_export_button', ...
    'ButtonPushedFcn', @exportSurfaceResults);
exportButton.Layout.Row    = 2;
exportButton.Layout.Column = 1;

% The parameter controls are built inside one tall content panel. Whenever
% the scroll panel changes size, the content width is adjusted to match.
parameterContentPanel = createProcessingParameterPanels(parameterScrollPanel, parameterDisplayData);
parameterScrollPanel.SizeChangedFcn = @resizeParameterContent;

%% CONNECT TABLE NAVIGATION TO THE SELECTED IMAGE

% The content panel can only be sized once the window has its real size on
% screen, so the figure is drawn first, the content is fitted, and the list
% is scrolled back to the first parameter group.
drawnow;
resizeParameterContent([], []);
drawnow;
scroll(parameterScrollPanel, 'top');
drawnow limitrate;

% Each tab remembers the last row the reviewer visited, so switching back to
% a tab shows the same result again. The guard flag marks selections made by
% the code itself, which the callbacks must ignore.
lastSelectedLocalIndexByGroup = zeros(1, numberOfGroups);
isSynchronizingSelection = false;

if numberOfResults == 0
    % With no results anywhere, the first tab opens with an empty message.
    activeGroupIndex = 1;
    resultsTabGroup.SelectedTab = resultTabs(activeGroupIndex);
    renderEmptyGroup(activeGroupIndex);
else
    % Otherwise the window opens on the first row of the first group that
    % has results, and that result is drawn.
    activeGroupIndex = firstNonemptyGroupIndex;
    lastSelectedLocalIndexByGroup(activeGroupIndex) = 1;
    resultsTabGroup.SelectedTab = resultTabs(activeGroupIndex);
    resultsTables(activeGroupIndex).Selection = 1;
    renderSelectedResult(stateIndicesByGroup{activeGroupIndex}(1), activeGroupIndex, 1);
end

% Finally the table and tab callbacks are attached. Doing this last means
% the initial selection above is never mistaken for a click by the user.
for groupIndex = 1:numberOfGroups
    resultsTables(groupIndex).SelectionChangedFcn = @handleTableSelection;
end
resultsTabGroup.SelectionChangedFcn = @handleTabSelection;

%% NESTED CALLBACKS AND HELPERS
% From here on, the window is open and everything happens in response to the
% reviewer. These functions are nested inside createBoneSurfaceReviewGUI, so
% they read and change its variables directly; that shared workspace is the
% window's memory between clicks.

    function resizeParameterContent(~, ~)
        %RESIZEPARAMETERCONTENT Fit grouped controls to the narrow viewport.
        % The content is kept slightly narrower than the scroll panel, so only
        % a vertical scrollbar appears, never a horizontal one.
        %
        % Inputs:
        %   ~ : Unused source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. The content panel width is updated in place.

        % While the window is closing, the panels may already be gone, and
        % there is nothing left to resize.
        if ~isvalid(parameterScrollPanel) || ~isvalid(parameterContentPanel)
            return;
        end

        % The content becomes 18 pixels narrower than the visible area (room
        % for the vertical scrollbar), but never narrower than 260 pixels.
        viewportWidth = parameterScrollPanel.InnerPosition(3);
        contentPosition = parameterContentPanel.Position;
        contentPosition(3) = max(260, viewportWidth - 18);
        parameterContentPanel.Position = contentPosition;
    end

    function handleTabSelection(~, eventData)
        %HANDLETABSELECTION Restore the remembered result for one source group.
        % Switching tabs shows the row last visited in that tab. An empty tab
        % clears the image, so no overlay appears under the wrong directory.
        %
        % Inputs:
        %   ~         : Unused tab-group source supplied by MATLAB.
        %   eventData : Tab event whose NewValue identifies the selected group.
        %
        % Outputs:
        %   None. The callback restores a table row or renders an empty state.

        % A change made by the code itself, or an event without a target tab,
        % is not a real tab switch and is skipped.
        if isSynchronizingSelection || isempty(eventData.NewValue)
            return;
        end

        % The new tab's group becomes active. If it has no results, the image
        % area shows the empty message and there is nothing more to do.
        activeGroupIndex = eventData.NewValue.UserData;
        if numberOfResultsByGroup(activeGroupIndex) == 0
            renderEmptyGroup(activeGroupIndex);
            return;
        end

        % The group reopens on its last visited row. On the first visit the
        % stored index is still 0, so it starts at row 1 instead.
        localResultIndex = lastSelectedLocalIndexByGroup(activeGroupIndex);
        if localResultIndex < 1 || localResultIndex > numberOfResultsByGroup(activeGroupIndex)
            localResultIndex = 1;
        end
        lastSelectedLocalIndexByGroup(activeGroupIndex) = localResultIndex;

        % That row is selected in the table. The guard flag stops the table
        % callback from treating this selection as a new click.
        isSynchronizingSelection = true;
        resultsTables(activeGroupIndex).Selection = localResultIndex;
        isSynchronizingSelection = false;

        % Finally the row is translated to its flat index and drawn.
        resultIndex = stateIndicesByGroup{activeGroupIndex}(localResultIndex);
        renderSelectedResult(resultIndex, activeGroupIndex, localResultIndex);
    end

    function handleTableSelection(sourceTable, eventData)
        %HANDLETABLESELECTION Render the stable result behind a selected row.
        % Clicking a row draws its result. MATLAB reports the row of the
        % underlying data even when the table is sorted on screen, so the
        % stored LocalResultIndex always leads to the right result.
        %
        % Inputs:
        %   sourceTable : Table whose UserData stores its source group index.
        %   eventData   : Selection event containing the selected data row.
        %
        % Outputs:
        %   None. The callback redraws the selected image and overlays.

        % Selections made by the code itself, and empty selections, are ignored.
        if isSynchronizingSelection || isempty(eventData.Selection)
            return;
        end

        % The selected data row must exist in the table.
        selectedDataRow = eventData.Selection(1);
        currentTableData = sourceTable.Data;
        if selectedDataRow < 1 || selectedDataRow > height(currentTableData)
            return;
        end

        % The table's group and the row's LocalResultIndex identify the result,
        % which is then looked up by its flat index, remembered for this tab,
        % and drawn.
        targetGroupIndex = sourceTable.UserData;
        localResultIndex = currentTableData.LocalResultIndex(selectedDataRow);
        resultIndex = stateIndicesByGroup{targetGroupIndex}(localResultIndex);
        activeGroupIndex = targetGroupIndex;
        lastSelectedLocalIndexByGroup(targetGroupIndex) = localResultIndex;
        renderSelectedResult(resultIndex, targetGroupIndex, localResultIndex);
    end

    function handleNormalVisibility(sourceCheckbox, ~)
        %HANDLENORMALVISIBILITY Show or hide the current normal overlay.
        % Only the visibility of the arrows changes; the selected row and the
        % result that will be exported stay exactly as they were.
        %
        % Inputs:
        %   sourceCheckbox : Checkbox containing the requested visibility.
        %   ~              : Unused event data supplied by MATLAB.
        %
        % Outputs:
        %   None. Existing normal graphics change visibility in place.

        % The arrows are found by their tag and shown or hidden to match the
        % checkbox, without redrawing anything else.
        normalOverlays = findall(imageAxes, 'Tag', 'bone_surface_review_normal_overlay');
        if sourceCheckbox.Value
            set(normalOverlays, 'Visible', 'on');
        else
            set(normalOverlays, 'Visible', 'off');
        end
    end

    function exportSurfaceResults(~, ~)
        %EXPORTSURFACERESULTS Save the reviewed grouped result on user request.
        % A file is only written when the reviewer presses Export, so simply
        % opening and closing the window never creates one.
        %
        % Inputs:
        %   ~ : Unused button source and event values supplied by MATLAB.
        %
        % Outputs:
        %   None. The callback writes one MAT-file and updates the export button.

        % The suggested file name carries the time of the export itself (not
        % of the extraction), and sits in the configured output directory.
        exportTimestamp       = char(datetime('now', 'Format', 'yyyyMMdd_HHmmss'));
        defaultOutputFileName = sprintf('boneSurface_%s.mat', exportTimestamp);
        defaultOutputFilePath = fullfile(outputDirectory, defaultOutputFileName);

        % The reviewer may change the folder and name. Cancelling is a normal
        % choice: nothing is saved and Export stays available.
        [selectedFileName, selectedDirectory] = uiputfile({'*.mat', 'MAT-files (*.mat)'}, 'Export bone surface results', defaultOutputFilePath);
        if isequal(selectedFileName, 0) || isequal(selectedDirectory, 0)
            return;
        end
        outputFilePath = fullfile(selectedDirectory, selectedFileName);

        % The original grouped input is saved together with its provenance,
        % not the flat arrays this window uses internally. If writing fails,
        % the reviewer is told and can try again.
        try
            save(outputFilePath, 'surfaceResults', 'extractionMetadata', '-v7.3');
        catch saveError
            alertMessage = sprintf('Could not export the surface results:\n\n%s', saveError.message);
            uialert(reviewFigure, alertMessage, 'Export failed', 'Icon', 'error');
            return;
        end

        % The results cannot change in this read-only window, so a second
        % export would only duplicate the file. The button is therefore
        % switched off after success, and the reviewer sees where it went.
        exportButton.Text = 'Exported';
        exportButton.Enable = 'off';
        alertMessage = sprintf('Surface results were saved to:\n\n%s', outputFilePath);
        uialert(reviewFigure, alertMessage, 'Export complete', 'Icon', 'success');
    end

    function renderEmptyGroup(groupIndexToRender)
        %RENDEREMPTYGROUP Clear the image for a source group without results.
        % Empty directories stay selectable, so the window mirrors the whole
        % extraction structure instead of hiding directories with no results.
        %
        % Input:
        %   groupIndexToRender : One-based empty source group index.
        %
        % Outputs:
        %   None. The axes and summary are replaced with an empty-group message.

        % Everything from the previous result is removed. The normal arrows
        % have hidden handles, which cla would miss, so they are deleted first.
        delete(findall(imageAxes, 'Tag', 'bone_surface_review_normal_overlay'));
        cla(imageAxes);
        legend(imageAxes, 'off');
        axis(imageAxes, 'off');

        % A centered message and the title both name the empty directory, so
        % the reviewer knows the tab is empty on purpose.
        emptyGroupName = char(string(groupMetadata(groupIndexToRender).name));
        emptyGroupMessage = sprintf('No bone-surface results are available in "%s".', emptyGroupName);
        text(imageAxes, 0.5, 0.5, emptyGroupMessage, ...
            'Units', 'normalized', ...
            'HorizontalAlignment', 'center', ...
            'VerticalAlignment', 'middle', ...
            'Interpreter', 'none');
        title(imageAxes, sprintf('%s: no result selected.', emptyGroupName), 'Interpreter', 'none');
    end

    function renderSelectedResult(resultIndex, groupIndexToRender, localResultIndex)
        %RENDERSELECTEDRESULT Draw one image, segmentation, and surface result.
        % Each selection redraws the one shared axes from scratch. This keeps
        % navigation fast and guarantees that nothing from the previous row
        % stays visible.
        %
        % Inputs:
        %   resultIndex       : Permanent flat index into aligned internal data.
        %   groupIndexToRender: One-based source group owning the result.
        %   localResultIndex  : One-based result position inside that group.
        %
        % Outputs:
        %   None. The central axes and summary label are updated in place.

        % The flat index gives the surface result and its ultrasound plane.
        % Images are stored as [width, height], so they are transposed into
        % MATLAB's usual [row, column] layout for display.
        currentResult  = flatSurfaceResults(resultIndex);
        currentPlane   = flatUltrasoundSequence(resultIndex).plane;
        displayedImage = currentPlane.image.';

        % plane.W and plane.H measure from the first to the last pixel centre,
        % so one pixel step is the size divided by (pixel count - 1). The
        % extraction code uses the same rule, so the displayed millimetres
        % agree with the saved results.
        imageWidthMm         = double(currentPlane.W);
        imageHeightMm        = double(currentPlane.H);
        numberOfImageRows    = size(displayedImage, 1);
        numberOfImageColumns = size(displayedImage, 2);
        pixelSpacingXYMm     = [imageWidthMm / (numberOfImageColumns - 1), imageHeightMm / (numberOfImageRows - 1)];

        % The previous drawing is cleared. The normal arrows have hidden
        % handles (so they stay out of the legend), which cla would miss, so
        % they are deleted explicitly first.
        delete(findall(imageAxes, 'Tag', 'bone_surface_review_normal_overlay'));
        cla(imageAxes);
        axis(imageAxes, 'on');

        % The image is drawn at its physical size with true proportions and
        % row 1 at the top, the way the probe sees it. Hold keeps it in place
        % while the overlays are added.
        imagesc(imageAxes, [0, imageWidthMm], [0, imageHeightMm], displayedImage);
        axis(imageAxes, 'image');
        imageAxes.YDir = 'reverse';
        imageAxes.XLim = [0, imageWidthMm];
        imageAxes.YLim = [0, imageHeightMm];
        colormap(imageAxes, gray(256));
        hold(imageAxes, 'on');

        % The matching segmentation is drawn first, underneath everything
        % else. Its record was already paired with this result by group and
        % sourceIndex, and the returned status says what could be shown.
        segmentationEntry = flatSegmentationResults(resultIndex);
        segmentationDisplayStatus = plotSegmentationOverlay(imageAxes, segmentationEntry, size(displayedImage), pixelSpacingXYMm);

        % On top come the extracted surface, its normal arrows (shown or hidden
        % per the checkbox), and a legend explaining every colour.
        plotSurfaceResult(imageAxes, currentResult, pixelSpacingXYMm);
        plotSurfaceNormals(imageAxes, currentResult, pixelSpacingXYMm, showNormalsCheckbox.Value);
        createReviewOverlayLegend(imageAxes);
        hold(imageAxes, 'off');

        % The first title line identifies the record: its position in the tab
        % and overall, then its sequence position, source index, and status.
        % Each argument line fills one " | " part of the format.
        identityText = sprintf('%s: %d/%d | Overall %d/%d | sequence %g | source %g | %s', ...
            char(string(groupMetadata(groupIndexToRender).name)), ...
            localResultIndex, numberOfResultsByGroup(groupIndexToRender), ...
            resultIndex, numberOfResults, ...
            currentResult.sequencePosition, ...
            currentResult.sourceIndex, ...
            currentResult.status);

        % The second line summarizes the extraction, so everything about the
        % selected result sits together in the title instead of being split
        % between the title and a label below the image.
        extractionSummaryText = sprintf('Segmentation: %s | Segments: %d | Observed: %.3g mm | Interpolated: %.3g mm | Mean confidence: %.3g | %s', ...
            char(segmentationDisplayStatus), ...
            currentResult.numberOfSegments, ...
            currentResult.observedLengthMm, ...
            currentResult.interpolatedLengthMm, ...
            currentResult.meanConfidence, ...
            describeSurfaceNormals(currentResult));

        % Both lines become the title, and the screen is refreshed.
        title(imageAxes, {identityText; extractionSummaryText}, 'Interpreter', 'none');
        drawnow limitrate;
    end
end



%% LOCAL FUNCTIONS
% Unlike the nested callbacks above, these are ordinary local functions. They
% see only their own inputs: first the input matching and validation, then
% the drawing helpers, and finally the builders for the parameter column.

function [flatSurfaceResults, flatSegmentationResults, flatUltrasoundSequence, groupMetadata, stateIndicesByGroup] = normalizeGroupedReviewInputs(surfaceResults, segmentationResults, ultrasoundSequence)
%NORMALIZEGROUPEDREVIEWINPUTS Validate groups and align records for rendering.
% The three inputs describe the same source directories, but their groups
% (and the records inside each group) may come in different orders. This
% function pairs them up once and returns three flat arrays in one shared
% order, so drawing a row never has to search for its matching records.
%
% Inputs:
%   surfaceResults      : Grouped extracted surface results.
%   segmentationResults : Grouped segmentation results.
%   ultrasoundSequence  : Grouped source ultrasound records.
%
% Outputs:
%   flatSurfaceResults      : Surface records in group/local display order.
%   flatSegmentationResults : Segmentation records aligned to surface records.
%   flatUltrasoundSequence  : Ultrasound records aligned to surface records.
%   groupMetadata           : Surface group name, bone, and path metadata.
%   stateIndicesByGroup     : Flat record indices for every surface group.

% First, each input must really be a grouped struct vector, not an older
% flat list of records.
requiredGroupFields = {'name', 'bone', 'path', 'data'};
validateReviewGroupedArray(surfaceResults,      requiredGroupFields, 'createBoneSurfaceReviewGUI:InvalidSurfaceResults',      'surfaceResults');
validateReviewGroupedArray(segmentationResults, requiredGroupFields, 'createBoneSurfaceReviewGUI:InvalidSegmentationResults', 'segmentationResults');
validateReviewGroupedArray(ultrasoundSequence,  requiredGroupFields, 'createBoneSurfaceReviewGUI:InvalidUltrasoundSequence',  'ultrasoundSequence');

% They can only describe the same directories if they have the same number
% of groups.
numberOfGroups = numel(surfaceResults);
if numel(segmentationResults) ~= numberOfGroups || numel(ultrasoundSequence) ~= numberOfGroups
    error('createBoneSurfaceReviewGUI:GroupSetMismatch', 'All review inputs must contain the same source-directory group set.');
end

% A group is identified by its (name, bone, path) triple. Each input's
% triples are read as string vectors, which makes them easy to compare.
[surfaceNames,      surfaceBones,      surfacePaths]      = readReviewGroupMetadata(surfaceResults,      'createBoneSurfaceReviewGUI:InvalidSurfaceResults',      'surfaceResults');
[segmentationNames, segmentationBones, segmentationPaths] = readReviewGroupMetadata(segmentationResults, 'createBoneSurfaceReviewGUI:InvalidSegmentationResults', 'segmentationResults');
[ultrasoundNames,   ultrasoundBones,   ultrasoundPaths]   = readReviewGroupMetadata(ultrasoundSequence,  'createBoneSurfaceReviewGUI:InvalidUltrasoundSequence',  'ultrasoundSequence');

% Matching by triple only works if no triple appears twice within an input.
validateUniqueReviewGroupIdentities(surfaceNames,      surfaceBones,      surfacePaths,      'surfaceResults');
validateUniqueReviewGroupIdentities(segmentationNames, segmentationBones, segmentationPaths, 'segmentationResults');
validateUniqueReviewGroupIdentities(ultrasoundNames,   ultrasoundBones,   ultrasoundPaths,   'ultrasoundSequence');

% The outputs start empty. groupMetadata keeps only each group's identity;
% the records themselves go into the three flat arrays. The two "used"
% flags later confirm that every segmentation and ultrasound group was
% matched by some surface group.
groupMetadataTemplate   = struct('name', '', 'bone', '', 'path', '');
groupMetadata           = repmat(groupMetadataTemplate, 1, numberOfGroups);
stateIndicesByGroup     = cell(1, numberOfGroups);
flatSurfaceResults      = struct([]);
flatSegmentationResults = struct([]);
flatUltrasoundSequence  = struct([]);
nextStateIndex          = 1;
usedSegmentationGroups  = false(1, numberOfGroups);
usedUltrasoundGroups    = false(1, numberOfGroups);

% Each input type must carry the record fields that the window reads later.
requiredSurfaceFields = { ...
    'sequencePosition', 'sourceIndex', 'status', 'numberOfSegments', ...
    'observedLengthMm', 'interpolatedLengthMm', 'meanConfidence', ...
    'surfaceRowByColumn', 'observedColumnMask', 'interpolatedColumnMask', 'segmentIdByColumn'};
requiredSegmentationFields = {'sourceIndex', 'pixelCoordinates'};
requiredUltrasoundFields   = {'sourceIndex', 'plane'};

% The surface groups set the display order. For each one, the segmentation
% and ultrasound group with the same identity are found and aligned to it.
for surfaceGroupIndex = 1:numberOfGroups
    % A matching group has the same name AND bone AND path. Exactly one
    % match must exist in each of the other two inputs.
    matchingSegmentationGroup = find( ...
        segmentationNames == surfaceNames(surfaceGroupIndex) & ...
        segmentationBones == surfaceBones(surfaceGroupIndex) & ...
        segmentationPaths == surfacePaths(surfaceGroupIndex));
    matchingUltrasoundGroup = find( ...
        ultrasoundNames == surfaceNames(surfaceGroupIndex) & ...
        ultrasoundBones == surfaceBones(surfaceGroupIndex) & ...
        ultrasoundPaths == surfacePaths(surfaceGroupIndex));
    if numel(matchingSegmentationGroup) ~= 1 || numel(matchingUltrasoundGroup) ~= 1
        error('createBoneSurfaceReviewGUI:GroupSetMismatch', 'No unique input groups match surfaceResults group %d.', surfaceGroupIndex);
    end

    % The matched groups are marked as used.
    usedSegmentationGroups(matchingSegmentationGroup) = true;
    usedUltrasoundGroups(matchingUltrasoundGroup)     = true;

    % With the three groups paired, their records are validated and each
    % record's sourceIndex is read for the record-level matching below.
    surfaceGroupData      = surfaceResults(surfaceGroupIndex).data;
    segmentationGroupData = segmentationResults(matchingSegmentationGroup).data;
    ultrasoundGroupData   = ultrasoundSequence(matchingUltrasoundGroup).data;
    surfaceSourceIndices      = validateReviewGroupRecords(surfaceGroupData,      requiredSurfaceFields,      'createBoneSurfaceReviewGUI:InvalidSurfaceResults',      'surfaceResults',      surfaceGroupIndex);
    segmentationSourceIndices = validateReviewGroupRecords(segmentationGroupData, requiredSegmentationFields, 'createBoneSurfaceReviewGUI:InvalidSegmentationResults', 'segmentationResults', matchingSegmentationGroup);
    ultrasoundSourceIndices   = validateReviewGroupRecords(ultrasoundGroupData,   requiredUltrasoundFields,   'createBoneSurfaceReviewGUI:InvalidUltrasoundSequence',  'ultrasoundSequence',  matchingUltrasoundGroup);

    % Records are matched by sourceIndex: for every surface record, ismember
    % finds the position of the same sourceIndex in the other two groups.
    % All three groups must hold exactly the same set of sourceIndex values,
    % with none missing and none extra.
    [hasSegmentation, segmentationLocalIndices] = ismember(surfaceSourceIndices, segmentationSourceIndices);
    [hasUltrasound,   ultrasoundLocalIndices]   = ismember(surfaceSourceIndices, ultrasoundSourceIndices);
    hasExactRecordSets = ...
        numel(surfaceSourceIndices) == numel(segmentationSourceIndices) && ...
        numel(surfaceSourceIndices) == numel(ultrasoundSourceIndices) && ...
        all(hasSegmentation) && all(hasUltrasound) && ...
        all(ismember(segmentationSourceIndices, surfaceSourceIndices)) && ...
        all(ismember(ultrasoundSourceIndices, surfaceSourceIndices));
    if ~hasExactRecordSets
        error('createBoneSurfaceReviewGUI:FrameSetMismatch', 'Surface, segmentation, and ultrasound records in group "%s" must contain identical sourceIndex sets.', surfaceNames(surfaceGroupIndex));
    end

    % The group receives the next run of flat indices, and its identity is
    % stored. An empty group stops here, with an empty run of indices.
    numberOfGroupResults = numel(surfaceGroupData);
    currentStateIndices = nextStateIndex:(nextStateIndex + numberOfGroupResults - 1);
    stateIndicesByGroup{surfaceGroupIndex} = currentStateIndices;
    groupMetadata(surfaceGroupIndex).name = surfaceResults(surfaceGroupIndex).name;
    groupMetadata(surfaceGroupIndex).bone = surfaceResults(surfaceGroupIndex).bone;
    groupMetadata(surfaceGroupIndex).path = surfaceResults(surfaceGroupIndex).path;
    if numberOfGroupResults == 0
        continue;
    end

    % The segmentation and ultrasound records are reordered into the surface
    % order using the positions found above. Whole records are kept, so any
    % optional fields travel along.
    surfaceDataRow      = reshape(surfaceGroupData, 1, []);
    segmentationDataRow = reshape(segmentationGroupData(segmentationLocalIndices), 1, []);
    ultrasoundDataRow   = reshape(ultrasoundGroupData(ultrasoundLocalIndices), 1, []);

    if isempty(flatSurfaceResults)
        % The first non-empty group starts the three flat arrays.
        flatSurfaceResults      = surfaceDataRow;
        flatSegmentationResults = segmentationDataRow;
        flatUltrasoundSequence  = ultrasoundDataRow;
    else
        % Later groups are appended in the same order to all three arrays.
        flatSurfaceResults      = [flatSurfaceResults, surfaceDataRow]; %#ok<AGROW>
        flatSegmentationResults = [flatSegmentationResults, segmentationDataRow]; %#ok<AGROW>
        flatUltrasoundSequence  = [flatUltrasoundSequence, ultrasoundDataRow]; %#ok<AGROW>
    end

    % The counter moves past this group's run of indices.
    nextStateIndex = nextStateIndex + numberOfGroupResults;
end

% Finally, a segmentation or ultrasound group that no surface group matched
% means the inputs describe different directories.
if ~all(usedSegmentationGroups) || ~all(usedUltrasoundGroups)
    error('createBoneSurfaceReviewGUI:GroupSetMismatch', 'All review inputs must contain the same source-directory group set.');
end
end


function validateReviewGroupedArray(groupedData, requiredFields, errorIdentifier, inputName)
%VALIDATEREVIEWGROUPEDARRAY Require a nonempty grouped outer struct vector.
% An older flat list of records is rejected here, before its sourceIndex
% values could be mistaken for keys that are unique across all directories.
%
% Inputs:
%   groupedData     : Candidate grouped review input.
%   requiredFields  : Required outer group field names.
%   errorIdentifier : Public error identifier for this input.
%   inputName       : Input name used in the validation message.
%
% Outputs:
%   None. The function throws for malformed or flat input.

% A grouped input is a non-empty struct vector whose groups carry name,
% bone, path, and data; anything else gets one clear error.
if ~isstruct(groupedData) || ~isvector(groupedData) || isempty(groupedData) || ~all(isfield(groupedData, requiredFields))
    error(errorIdentifier, '%s must be a non-empty grouped struct vector containing name, bone, path, and data. Flat input is unsupported.', inputName);
end
end


function [groupNames, groupBones, groupPaths] = readReviewGroupMetadata(groupedData, errorIdentifier, inputName)
%READREVIEWGROUPMETADATA Validate and normalize exact group identity fields.
% Group labels may be character vectors or strings. They are converted to
% strings for comparison only; the original labels shown in the tabs and
% saved on export are left untouched.
%
% Inputs:
%   groupedData     : Grouped review input whose metadata is being read.
%   errorIdentifier : Public error identifier for malformed metadata.
%   inputName       : Input name used in validation messages.
%
% Outputs:
%   groupNames : Row string vector of group names.
%   groupBones : Row string vector of bone labels.
%   groupPaths : Row string vector of source paths.

% One output slot per group is prepared before reading.
numberOfGroups = numel(groupedData);
groupNames = strings(1, numberOfGroups);
groupBones = strings(1, numberOfGroups);
groupPaths = strings(1, numberOfGroups);

% Each group's identity is checked and then stored.
for groupIndex = 1:numberOfGroups
    % Name, bone, and path must each be a single piece of text, or the
    % comparisons used for matching would misbehave.
    metadataValues = {groupedData(groupIndex).name, groupedData(groupIndex).bone, groupedData(groupIndex).path};
    if ~all(cellfun(@isReviewTextScalar, metadataValues))
        error(errorIdentifier, '%s group %d has invalid name, bone, or path metadata.', inputName, groupIndex);
    end

    % A missing string cannot be compared, and a group cannot be labelled by
    % an empty name or bone.
    normalizedMetadata = string(metadataValues);
    if any(ismissing(normalizedMetadata)) || ...
            strlength(string(groupedData(groupIndex).name)) == 0 || ...
            strlength(string(groupedData(groupIndex).bone)) == 0
        error(errorIdentifier, '%s group %d has invalid name, bone, or path metadata.', inputName, groupIndex);
    end

    % The checked labels are stored as strings for matching.
    groupNames(groupIndex) = string(groupedData(groupIndex).name);
    groupBones(groupIndex) = string(groupedData(groupIndex).bone);
    groupPaths(groupIndex) = string(groupedData(groupIndex).path);
end
end


function validateUniqueReviewGroupIdentities(groupNames, groupBones, groupPaths, inputName)
%VALIDATEUNIQUEREVIEWGROUPIDENTITIES Reject duplicate metadata tuples.
% Groups from different inputs are paired by their (name, bone, path) triple,
% so within one input each triple must appear only once.
%
% Inputs:
%   groupNames : Normalized group-name string vector.
%   groupBones : Normalized bone-label string vector.
%   groupPaths : Normalized source-path string vector.
%   inputName  : Input name used in the validation message.
%
% Outputs:
%   None. The function throws when a duplicate identity is found.

% Every group counts how many groups share its full triple; a count above
% one (itself) means a duplicate.
for groupIndex = 1:numel(groupNames)
    duplicateMask = groupNames == groupNames(groupIndex) & ...
        groupBones == groupBones(groupIndex) & ...
        groupPaths == groupPaths(groupIndex);
    if nnz(duplicateMask) > 1
        error('createBoneSurfaceReviewGUI:DuplicateGroupIdentity', '%s contains a duplicate group identity at position %d.', inputName, groupIndex);
    end
end
end


function sourceIndices = validateReviewGroupRecords(groupData, requiredFields, errorIdentifier, inputName, groupIndex)
%VALIDATEREVIEWGROUPRECORDS Validate one group and its local source keys.
% A sourceIndex only has to be unique inside its own group, so the same
% number may safely appear in a different directory's tab.
%
% Inputs:
%   groupData      : Candidate group-local record struct vector.
%   requiredFields : Fields needed from every record by the review GUI.
%   errorIdentifier: Public error identifier for this input type.
%   inputName      : Input name used in validation messages.
%   groupIndex     : One-based input group index used in messages.
%
% Output:
%   sourceIndices : Row vector of validated group-local source indices.

% The group's records must be a struct vector (an empty group is fine), and
% every record must carry the fields the window will read.
if ~isstruct(groupData) || (~isempty(groupData) && ~isvector(groupData)) || ...
        (~isempty(groupData) && ~all(isfield(groupData, requiredFields)))
    error(errorIdentifier, '%s group %d data records are missing required review fields.', inputName, groupIndex);
end

% Each record then needs one finite sourceIndex, which is collected, and its
% type-specific contents are checked so a bad record fails now rather than
% when its row is clicked.
sourceIndices = zeros(1, numel(groupData));
for localIndex = 1:numel(groupData)
    sourceIndex = groupData(localIndex).sourceIndex;
    if ~isnumeric(sourceIndex) || ~isscalar(sourceIndex) || ~isreal(sourceIndex) || ~isfinite(sourceIndex)
        error(errorIdentifier, '%s group %d local sourceIndex %d must be finite and scalar.', inputName, groupIndex, localIndex);
    end
    sourceIndices(localIndex) = double(sourceIndex);
    validateReviewRecordDetails(groupData(localIndex), inputName, groupIndex, localIndex, errorIdentifier);
end

% Finally, no sourceIndex may repeat within the group, or records could not
% be matched one to one.
if numel(unique(sourceIndices)) ~= numel(sourceIndices)
    error(errorIdentifier, '%s group %d contains duplicate sourceIndex values.', inputName, groupIndex);
end
end


function validateReviewRecordDetails(record, inputName, groupIndex, localIndex, errorIdentifier)
%VALIDATEREVIEWRECORDDETAILS Check fields consumed after group matching.
% These checks run while the inputs are prepared, so a malformed record
% stops the window from opening instead of crashing later when its row is
% clicked.
%
% Inputs:
%   record          : One surface, segmentation, or ultrasound record.
%   inputName       : Input category selecting the relevant validation branch.
%   groupIndex      : One-based outer input group index used in messages.
%   localIndex      : One-based local record index used in messages.
%   errorIdentifier : Public error identifier for this input category.
%
% Outputs:
%   None. The function throws when display data is malformed.

% Each input type is used differently, so each gets its own checks.
switch inputName
    case 'surfaceResults'
        % A surface record feeds the table, so it needs a finite sequence
        % position, a text status, and four numeric summaries without Inf.
        hasValidSequencePosition = ...
            isnumeric(record.sequencePosition) && ...
            isscalar(record.sequencePosition) && ...
            isreal(record.sequencePosition) && ...
            isfinite(record.sequencePosition);
        hasValidStatus = isReviewTextScalar(record.status) && ~ismissing(string(record.status));
        scalarSummaryValues = [record.numberOfSegments, record.observedLengthMm, record.interpolatedLengthMm, record.meanConfidence];
        hasValidSummaries = isnumeric(scalarSummaryValues) && isreal(scalarSummaryValues) && numel(scalarSummaryValues) == 4 && ...
            all(~isinf(scalarSummaryValues));

        % It also feeds the overlay, which reads four per-column vectors. Each
        % of the first four lines checks one vector, and the last three check
        % that all four have the same length.
        surfaceRows      = record.surfaceRowByColumn;
        observedMask     = record.observedColumnMask;
        interpolatedMask = record.interpolatedColumnMask;
        segmentIds       = record.segmentIdByColumn;
        hasValidColumnData = ...
            isnumeric(surfaceRows) && isvector(surfaceRows) && isreal(surfaceRows) && ...
            (islogical(observedMask) || isnumeric(observedMask)) && isvector(observedMask) && ...
            (islogical(interpolatedMask) || isnumeric(interpolatedMask)) && isvector(interpolatedMask) && ...
            isnumeric(segmentIds) && isvector(segmentIds) && ...
            numel(observedMask) == numel(surfaceRows) && ...
            numel(interpolatedMask) == numel(surfaceRows) && ...
            numel(segmentIds) == numel(surfaceRows);

        % Any failed check rejects the record with one message.
        if ~(hasValidSequencePosition && hasValidStatus && hasValidSummaries && hasValidColumnData)
            error(errorIdentifier, 'surfaceResults group %d, local position %d contains invalid table or surface-overlay values.', groupIndex, localIndex);
        end

    case 'segmentationResults'
        % A segmentation record must at least have boundary points as a
        % finite N-by-2 [row, column] list (the mask is optional).
        pixelCoordinates = record.pixelCoordinates;
        if ~isnumeric(pixelCoordinates) || ~isreal(pixelCoordinates) || ...
                ~ismatrix(pixelCoordinates) || ...
                size(pixelCoordinates, 2) ~= 2 || ...
                any(~isfinite(pixelCoordinates(:)))
            error(errorIdentifier, 'segmentationResults group %d, local position %d must contain finite N-by-2 pixelCoordinates.', groupIndex, localIndex);
        end

    case 'ultrasoundSequence'
        % An ultrasound record's plane must be one struct with every field
        % used for drawing.
        plane = record.plane;
        requiredPlaneFields = {'image', 'W', 'H', 'nRows', 'nCols'};
        if ~isstruct(plane) || ~isscalar(plane) || ~all(isfield(plane, requiredPlaneFields))
            error(errorIdentifier, 'ultrasoundSequence group %d, local position %d has an invalid plane.', groupIndex, localIndex);
        end

        % The image must be a real, finite, non-empty 2D array. Only then is
        % its displayed (transposed) size meaningful; otherwise NaN makes the
        % size comparison below fail on purpose.
        hasValidImage = isnumeric(plane.image) && ismatrix(plane.image) && ...
            ~isempty(plane.image) && isreal(plane.image) && ...
            all(isfinite(double(plane.image(:))));
        if hasValidImage
            displayedImageSize = size(plane.image.');
        else
            displayedImageSize = [nan, nan];
        end

        % The physical size W and H must be positive finite numbers, nRows
        % and nCols must match the displayed image, and the image needs at
        % least 2 rows and columns, because the pixel spacing divides by
        % (count - 1). One line per field.
        hasValidGeometry = ...
            isnumeric(plane.W) && isscalar(plane.W) && isreal(plane.W) && isfinite(plane.W) && plane.W > 0 && ...
            isnumeric(plane.H) && isscalar(plane.H) && isreal(plane.H) && isfinite(plane.H) && plane.H > 0 && ...
            isnumeric(plane.nRows) && isscalar(plane.nRows) && ...
            isnumeric(plane.nCols) && isscalar(plane.nCols) && ...
            isequal(displayedImageSize, [plane.nRows, plane.nCols]) && ...
            plane.nRows > 1 && plane.nCols > 1;

        % A bad image or bad geometry rejects the record with one message.
        if ~(hasValidImage && hasValidGeometry)
            error(errorIdentifier, 'ultrasoundSequence group %d, local position %d has invalid image geometry.', groupIndex, localIndex);
        end
end
end


function isScalarText = isReviewTextScalar(value)
%ISREVIEWTEXTSCALAR Return whether a value is one text scalar.
% Group matching compares labels with ==, which misbehaves on text arrays,
% so only single pieces of text are accepted as labels.
%
% Input:
%   value : Candidate character or string value.
%
% Output:
%   isScalarText : True for a character row or scalar string.

% A character row (or '') or exactly one string counts as a single text.
isScalarText = ...
    (ischar(value) && (isrow(value) || isempty(value))) || ...
    (isstring(value) && isscalar(value));
end


function displayStatus = plotSegmentationOverlay(targetAxes, segmentationEntry, expectedImageSize, pixelSpacingXYMm)
%PLOTSEGMENTATIONOVERLAY Draw the selected bone segmentation over B-mode.
% A valid mask is shown as a light yellow fill with its outline. Older
% results that only stored boundary points get those points drawn instead.
%
% Inputs:
%   targetAxes        : Axes that already display the selected B-mode image.
%   segmentationEntry : One matching segmentation result record.
%   expectedImageSize : Size vector of the displayed B-mode image.
%   pixelSpacingXYMm  : Horizontal and vertical pixel spacing in millimetres.
%
% Outputs:
%   displayStatus     : Text describing whether a mask, coordinates, or no
%                       segmentation could be displayed.

% The status starts as "unavailable" and is only changed by a branch that
% actually draws something. All segmentation graphics share one yellow.
displayStatus = "unavailable";
segmentationColor = [1.00, 0.80, 0.05];

% The filled mask is the richest view, so it is tried first.
if isfield(segmentationEntry, 'segmentationMask')
    % A usable mask is a non-empty 2D logical or real numeric array with
    % exactly the image's size.
    candidateMask = segmentationEntry.segmentationMask;
    isValidMask = ~isempty(candidateMask) && ismatrix(candidateMask) && ...
        (islogical(candidateMask) || isnumeric(candidateMask)) && ...
        isreal(candidateMask) && ...
        isequal(size(candidateMask), expectedImageSize(1:2));

    % A numeric mask must also contain only 0 and 1, so a soft or corrupt
    % array is never shown as if it were an accepted segmentation.
    if isValidMask && isnumeric(candidateMask)
        isValidMask = all(isfinite(candidateMask(:))) && all(candidateMask(:) == 0 | candidateMask(:) == 1);
    end

    % Only a valid mask that marks at least one pixel is drawn.
    if isValidMask && any(candidateMask(:))
        segmentationMask = logical(candidateMask);

        % The fill is a separate yellow RGB image, so the axes' gray colormap
        % stays untouched. The mask sets its transparency: 12% yellow over
        % segmented pixels, fully transparent everywhere else.
        colorOverlay = zeros([expectedImageSize(1:2), 3], 'double');
        colorOverlay(:, :, 1) = segmentationColor(1);
        colorOverlay(:, :, 2) = segmentationColor(2);
        colorOverlay(:, :, 3) = segmentationColor(3);
        image(targetAxes, colorOverlay, ...
            'XData', [0, (expectedImageSize(2) - 1) * pixelSpacingXYMm(1)], ...
            'YData', [0, (expectedImageSize(1) - 1) * pixelSpacingXYMm(2)], ...
            'AlphaData', 0.12 * double(segmentationMask), ...
            'HitTest', 'off');

        % Each connected region's outline is drawn as its own line, so two
        % separate regions are never joined by a misleading diagonal. Pixel
        % indices start at 1 while the physical origin is 0, hence the - 1.
        boundaries = bwboundaries(segmentationMask, 8, 'noholes');
        for boundaryIndex = 1:numel(boundaries)
            currentBoundary = boundaries{boundaryIndex};
            boundaryXMm = (currentBoundary(:, 2) - 1) * pixelSpacingXYMm(1);
            boundaryYMm = (currentBoundary(:, 1) - 1) * pixelSpacingXYMm(2);
            plot(targetAxes, boundaryXMm, boundaryYMm, '-', ...
                'Color', segmentationColor, ...
                'LineWidth', 1.1, ...
                'HandleVisibility', 'off');
        end

        % The mask was drawn, so the fallback below is not needed.
        displayStatus = "mask";
        return;
    end
end

% Without a usable mask, the older exported [row, column] boundary points
% are the fallback. A record without them has nothing to show.
if ~isfield(segmentationEntry, 'pixelCoordinates')
    return;
end

% The points must be a finite, non-empty N-by-2 list to be drawn.
pixelCoordinates = segmentationEntry.pixelCoordinates;
isValidCoordinates = isnumeric(pixelCoordinates) && isreal(pixelCoordinates) && ...
    ismatrix(pixelCoordinates) && size(pixelCoordinates, 2) == 2 && ...
    all(isfinite(pixelCoordinates(:)));
if ~isValidCoordinates || isempty(pixelCoordinates)
    return;
end

% Points outside the image are dropped (first line checks the row, second
% the column). If none are left, there is nothing to draw.
insideImage = pixelCoordinates(:, 1) >= 1 & pixelCoordinates(:, 1) <= expectedImageSize(1) & ...
              pixelCoordinates(:, 2) >= 1 & pixelCoordinates(:, 2) <= expectedImageSize(2);
pixelCoordinates = pixelCoordinates(insideImage, :);
if isempty(pixelCoordinates)
    return;
end

% The remaining points are converted to millimetres, like the image and
% mask, and drawn as small yellow dots.
coordinateXMm = (pixelCoordinates(:, 2) - 1) * pixelSpacingXYMm(1);
coordinateYMm = (pixelCoordinates(:, 1) - 1) * pixelSpacingXYMm(2);
plot(targetAxes, coordinateXMm, coordinateYMm, '.', ...
    'Color', segmentationColor, ...
    'MarkerSize', 5, ...
    'HandleVisibility', 'off');
displayStatus = "boundary coordinates";
end


function plotSurfaceResult(targetAxes, surfaceResult, pixelSpacingXYMm)
%PLOTSURFACERESULT Draw raw and refined bone-surface review overlays.
% The raw traced segments appear as thin magenta lines. The final surface is
% drawn as points: red where the bone was observed and cyan where a gap was
% filled in, so inferred parts are easy to spot.
%
% Inputs:
%   targetAxes        : Axes that already display the source B-mode image.
%   surfaceResult     : One extracted surface result record.
%   pixelSpacingXYMm  : Horizontal and vertical pixel spacing in millimetres.
%
% Outputs:
%   None. The function adds surface overlays to targetAxes.

% The final surface gives one row (depth) per image column.
finalSurfaceRows = reshape(surfaceResult.surfaceRowByColumn, 1, []);

% Newer results also store the raw surface before refinement. Older results
% lack it, so their final surface stands in as the raw one.
if isfield(surfaceResult, 'rawSurfaceRowByColumn') && numel(surfaceResult.rawSurfaceRowByColumn) == numel(finalSurfaceRows)
    rawSurfaceRows = reshape(surfaceResult.rawSurfaceRowByColumn, 1, []);
else
    rawSurfaceRows = finalSurfaceRows;
end

% Each accepted raw segment is drawn as its own magenta line, so a rejected
% gap between segments never looks like one continuous surface. Segment id 0
% (or NaN) marks columns that belong to no segment and is skipped.
segmentIds = unique(surfaceResult.segmentIdByColumn);
segmentIds = segmentIds(isfinite(segmentIds) & segmentIds > 0);
for segmentId = reshape(segmentIds, 1, [])
    segmentColumns = find(surfaceResult.segmentIdByColumn == segmentId);
    segmentXMm = (segmentColumns - 1) * pixelSpacingXYMm(1);
    segmentYMm = (rawSurfaceRows(segmentColumns) - 1) * pixelSpacingXYMm(2);
    plot(targetAxes, segmentXMm, segmentYMm, '-', ...
        'Color', [0.90, 0.10, 0.80], ...
        'LineWidth', 0.9, ...
        'HandleVisibility', 'off');
end

% The final surface is split into columns the image actually showed and
% columns that were filled in across a gap.
observedColumnMask     = reshape(logical(surfaceResult.observedColumnMask), 1, []);
interpolatedColumnMask = reshape(logical(surfaceResult.interpolatedColumnMask), 1, []);

% Observed columns are drawn as red points.
observedColumns = find(observedColumnMask);
observedXMm = (observedColumns - 1) * pixelSpacingXYMm(1);
observedYMm = (finalSurfaceRows(observedColumns) - 1) * pixelSpacingXYMm(2);
plot(targetAxes, observedXMm, observedYMm, '.', ...
    'Color', [1.00, 0.15, 0.10], ...
    'MarkerSize', 10, ...
    'HandleVisibility', 'off');

% Filled-in columns are drawn as cyan points, so the reviewer can see
% exactly which parts of the surface were inferred.
interpolatedColumns = find(interpolatedColumnMask);
interpolatedXMm = (interpolatedColumns - 1) * pixelSpacingXYMm(1);
interpolatedYMm = (finalSurfaceRows(interpolatedColumns) - 1) * pixelSpacingXYMm(2);
plot(targetAxes, interpolatedXMm, interpolatedYMm, '.', ...
    'Color', [0.00, 0.90, 1.00], ...
    'MarkerSize', 10, ...
    'HandleVisibility', 'off');
end


function plotSurfaceNormals(targetAxes, surfaceResult, pixelSpacingXYMm, normalsAreVisible)
%PLOTSURFACENORMALS Draw a sparse physical-length normal overlay.
% The saved result has a normal for every point of the dense surface curve.
% Drawing them all would be unreadable, so only about one arrow every 3 mm
% is shown. The stored result itself is not changed or thinned out.
%
% Inputs:
%   targetAxes       : Axes that already display the source B-mode image.
%   surfaceResult    : Extracted surface result, possibly historical.
%   pixelSpacingXYMm : Horizontal and vertical pixel spacing in millimetres.
%   normalsAreVisible: Logical display state from the review checkbox.
%
% Outputs:
%   None. A green quiver overlay is added when compatible normals exist.

% Older results may have no normals, or malformed ones; then no arrows are
% drawn and the rest of the review still works.
[normalDataAreAvailable, validNormalMask] = inspectSurfaceNormalData(surfaceResult);
if ~normalDataAreAvailable || ~any(validNormalMask)
    return;
end

% Arrows are spaced per segment, so every curve point needs its segment id.
% It is looked up through the point's column, which must be a whole number
% inside the image; otherwise the data is unusable and nothing is drawn.
surfaceCoordinatesXY = double(surfaceResult.surfaceCoordinatesXY);
surfaceColumns = surfaceCoordinatesXY(:, 1);
segmentIdByColumn = reshape(surfaceResult.segmentIdByColumn, 1, []);
if any(surfaceColumns ~= round(surfaceColumns)) || any(surfaceColumns < 1) || any(surfaceColumns > numel(segmentIdByColumn))
    return;
end
pointSegmentIds = double(segmentIdByColumn(surfaceColumns));

% With segments known, roughly one point every 3 mm along each segment is
% chosen to carry an arrow.
displayRows = selectNormalDisplayRows(surfaceCoordinatesXY, pointSegmentIds, validNormalMask, pixelSpacingXYMm, 3);
if isempty(displayRows)
    return;
end

% Each arrow starts on the curve (converted to millimetres) and is 2 mm
% long. It starts visible or hidden to match the checkbox.
basePointsMm = (surfaceCoordinatesXY(displayRows, :) - 1) .* pixelSpacingXYMm;
arrowVectorsMm = 2 .* double(surfaceResult.surfaceNormalXY(displayRows, :));
if normalsAreVisible
    overlayVisibility = 'on';
else
    overlayVisibility = 'off';
end

% The arrows are drawn in green at their true length (scale 0 with
% AutoScale off). The tag lets the checkbox find them later, and hidden
% handles keep them out of the legend.
quiver(targetAxes, basePointsMm(:, 1), basePointsMm(:, 2), arrowVectorsMm(:, 1), arrowVectorsMm(:, 2), 0, ...
    'AutoScale', 'off', ...
    'Color', [0.10, 0.80, 0.20], ...
    'LineWidth', 1.1, ...
    'MaxHeadSize', 0.7, ...
    'Tag', 'bone_surface_review_normal_overlay', ...
    'Visible', overlayVisibility, ...
    'HandleVisibility', 'off');
end


function createReviewOverlayLegend(targetAxes)
%CREATEREVIEWOVERLAYLEGEND Create a stable MATLAB legend for review overlays.
% Some records have no segmentation or surface to draw, yet the legend should
% always list every overlay in the same way. Invisible stand-in lines (with
% NaN data) provide those entries without adding marks to the image.
%
% Input:
%   targetAxes : Axes containing the ultrasound review visualization.
%
% Outputs:
%   None. A standard MATLAB legend is attached to targetAxes.

% One invisible stand-in is made per overlay type, styled exactly like the
% real overlay, so its legend entry shows the right colour and marker.
segmentationProxy = plot(targetAxes, NaN, NaN, '-', ...
    'Color', [1.00, 0.80, 0.05], ...
    'LineWidth', 1.2, ...
    'DisplayName', 'Segmentation');
rawSurfaceProxy = plot(targetAxes, NaN, NaN, '-', ...
    'Color', [0.90, 0.10, 0.80], ...
    'LineWidth', 0.9, ...
    'DisplayName', 'Raw surface');
observedSurfaceProxy = plot(targetAxes, NaN, NaN, '.', ...
    'Color', [1.00, 0.15, 0.10], ...
    'MarkerSize', 10, ...
    'DisplayName', 'Final observed');
interpolatedSurfaceProxy = plot(targetAxes, NaN, NaN, '.', ...
    'Color', [0.00, 0.90, 1.00], ...
    'MarkerSize', 10, ...
    'DisplayName', 'Final interpolated');
normalProxy = plot(targetAxes, NaN, NaN, '-', ...
    'Color', [0.10, 0.80, 0.20], ...
    'LineWidth', 1.1, ...
    'Marker', '>', ...
    'MarkerSize', 5, ...
    'DisplayName', 'Probe-facing normal');

% The legend is built from these stand-ins only. AutoUpdate is off so that
% graphics added later never sneak in as extra entries.
legendEntries = [segmentationProxy, rawSurfaceProxy, observedSurfaceProxy, interpolatedSurfaceProxy, normalProxy];
reviewLegend = legend(targetAxes, legendEntries, ...
    'Location', 'northeast', ...
    'AutoUpdate', 'off', ...
    'Interpreter', 'none');

% A tag makes the legend easy to find in tests, and the box frames it.
reviewLegend.Tag = 'bone_surface_review_overlay_legend';
reviewLegend.Box = 'on';
end


function displayRows = selectNormalDisplayRows(surfaceCoordinatesXY, pointSegmentIds, validNormalMask, pixelSpacingXYMm, displaySpacingMm)
%SELECTNORMALDISPLAYROWS Select arrows by cumulative within-segment distance.
% Arrows are spaced by distance travelled along the curve, not by a fixed
% number of columns. That keeps them evenly spread on steep surfaces as
% well as flat ones.
%
% Inputs:
%   surfaceCoordinatesXY : N-by-2 dense curve coordinates in pixels.
%   pointSegmentIds      : N-by-1 segment label aligned with the coordinates.
%   validNormalMask      : N-by-1 rows eligible for display.
%   pixelSpacingXYMm     : [x,y] millimetres per pixel.
%   displaySpacingMm     : Approximate cumulative distance between arrows.
%
% Outputs:
%   displayRows : Coordinate-row indices selected for quiver display.

% The selection starts empty and grows one segment at a time. Segment ids
% 0 and below mean "no segment" and are left out.
displayRows = zeros(0, 1);
positiveSegmentIds = unique(pointSegmentIds(pointSegmentIds > 0), 'stable');

% Each segment is handled on its own, so spacing restarts at every segment.
for segmentIndex = 1:numel(positiveSegmentIds)
    % The curve points that belong to this segment are collected first.
    segmentRows = find(pointSegmentIds == positiveSegmentIds(segmentIndex));
    if isempty(segmentRows)
        continue;
    end

    % For each point, the distance travelled along the segment so far is
    % computed in millimetres. Only points with a usable normal can carry
    % an arrow, so a segment without any is skipped.
    segmentPointsMm = (surfaceCoordinatesXY(segmentRows, :) - 1) .* pixelSpacingXYMm;
    cumulativeDistanceMm = [0; cumsum(vecnorm(diff(segmentPointsMm), 2, 2))];
    validLocalRows = find(validNormalMask(segmentRows));
    if isempty(validLocalRows)
        continue;
    end

    % The first usable point always gets an arrow. After that, a point gets
    % the next arrow once it lies at least displaySpacingMm further along
    % the curve than the previous arrow.
    selectedLocalRows = validLocalRows(1);
    lastSelectedDistanceMm = cumulativeDistanceMm(selectedLocalRows);
    for candidateIndex = 2:numel(validLocalRows)
        candidateLocalRow = validLocalRows(candidateIndex);
        if cumulativeDistanceMm(candidateLocalRow) - lastSelectedDistanceMm >= displaySpacingMm
            selectedLocalRows(end + 1, 1) = candidateLocalRow; %#ok<AGROW>
            lastSelectedDistanceMm = cumulativeDistanceMm(candidateLocalRow);
        end
    end

    % The chosen points are translated back to rows of the whole curve.
    displayRows = [displayRows; segmentRows(selectedLocalRows)]; %#ok<AGROW>
end
end


function description = describeSurfaceNormals(surfaceResult)
%DESCRIBESURFACENORMALS Build the compact normal-availability summary.
% Older records without normals simply report "unavailable", so they can
% still be reviewed instead of stopping the window from opening.
%
% Inputs:
%   surfaceResult : One current or historical extracted-surface record.
%
% Outputs:
%   description : Character vector suitable for the result summary label.

% Without usable normal data, the summary says so plainly.
[normalDataAreAvailable, validNormalMask] = inspectSurfaceNormalData(surfaceResult);
if ~normalDataAreAvailable
    description = 'Normals: unavailable';
    return;
end

% Otherwise it reports how many of the curve points have a valid normal.
description = sprintf('Valid normals: %d/%d', nnz(validNormalMask), size(surfaceResult.surfaceCoordinatesXY, 1));
end


function [normalDataAreAvailable, validNormalMask] = inspectSurfaceNormalData(surfaceResult)
%INSPECTSURFACENORMALDATA Safely inspect optional current-schema fields.
% Normals are optional, so this check is deliberately forgiving: old files
% can still be reviewed, and malformed or non-finite normals are simply
% left out of the overlay.
%
% Inputs:
%   surfaceResult : One extracted-surface result record.
%
% Outputs:
%   normalDataAreAvailable : True when both fields have row-aligned shapes.
%   validNormalMask        : Logical rows that are masked valid and finite.

% The answer starts as "no normals", so every early return below is safe.
normalDataAreAvailable = false;
validNormalMask = false(0, 1);

% Older results do not contain the three normal-related fields at all.
if ~isfield(surfaceResult, 'surfaceNormalXY') || ...
        ~isfield(surfaceResult, 'surfaceNormalMask') || ...
        ~isfield(surfaceResult, 'surfaceCoordinatesXY')
    return;
end

% With N curve points, the normals must be an N-by-2 numeric array and the
% mask an N-by-1 logical array, so each normal lines up with its point.
numberOfPoints = size(surfaceResult.surfaceCoordinatesXY, 1);
surfaceNormalXY = surfaceResult.surfaceNormalXY;
surfaceNormalMask = surfaceResult.surfaceNormalMask;
if ~isnumeric(surfaceNormalXY) || ~isequal(size(surfaceNormalXY), [numberOfPoints, 2]) || ...
        ~islogical(surfaceNormalMask) || ~isequal(size(surfaceNormalMask), [numberOfPoints, 1])
    return;
end

% The data is usable. A single normal counts as valid when the mask allows
% it and both of its components are finite.
normalDataAreAvailable = true;
validNormalMask = surfaceNormalMask & all(isfinite(surfaceNormalXY), 2);
end


function parameterDisplayData = buildProcessingParameterDisplayData(extractionOptions)
%BUILDPROCESSINGPARAMETERDISPLAYDATA Prepare nested JSON settings for the GUI.
% The JSON settings are nested, but the parameter column needs a simple
% list. Flattening them keeps every setting (including ones added in the
% future) together with its readable name, value, and description.
%
% Inputs:
%   extractionOptions : Scalar struct decoded from boneSurfaceExtraction.json.
%
% Outputs:
%   parameterDisplayData : Table containing group, name, value, and help text.

% The settings are walked recursively from the top, and the four resulting
% columns become one table with one row per setting.
[groupNames, parameterNames, valueTexts, descriptions] = flattenParameterStruct(extractionOptions, '');
parameterDisplayData = table(groupNames, parameterNames, valueTexts, descriptions, 'VariableNames', {'Group', 'Parameter', 'Value', 'Description'});
end


function parameterContentPanel = createProcessingParameterPanels(parameterScrollPanel, parameterDisplayData)
%CREATEPROCESSINGPARAMETERPANELS Build grouped read-only parameter controls.
% Each algorithm stage gets a titled panel. Inside it, every setting shows
% its name next to a gray, read-only value, with a wrapped explanation on
% the line below.
%
% Inputs:
%   parameterScrollPanel : Scrollable parent panel in the GUI right column.
%   parameterDisplayData : Table containing grouped parameter display text.
%
% Outputs:
%   parameterContentPanel: Tall child panel that contains all group panels.

% The groups are listed in the order they first appear in the JSON.
groupNames = unique(parameterDisplayData.Group, 'stable');
numberOfGroups = numel(groupNames);

% Every row gets a fixed pixel height. That keeps each description fully
% readable and lets the total content height be calculated up front, which
% the scroll panel needs in order to scroll.
parameterRowHeight         = 28;
descriptionRowHeight       = 52;
innerRowSpacing            = 2;
groupTitleAndPaddingHeight = 34;
outerGroupSpacing          = 8;
groupPanelHeights = zeros(1, numberOfGroups);

% A group panel's height is its title and padding, plus two rows per
% setting, plus the small gaps between those rows.
for groupIndex = 1:numberOfGroups
    numberOfGroupParameters = nnz(parameterDisplayData.Group == groupNames(groupIndex));
    numberOfInnerRows = 2 * numberOfGroupParameters;
    groupPanelHeights(groupIndex) = groupTitleAndPaddingHeight + ...
        numberOfGroupParameters * (parameterRowHeight + descriptionRowHeight) + ...
        max(0, numberOfInnerRows - 1) * innerRowSpacing;
end

% Adding the gaps between panels gives the full content height. The width
% follows the scroll panel, leaving room for its scrollbar.
totalContentHeight = sum(groupPanelHeights) + max(0, numberOfGroups - 1) * outerGroupSpacing + 2;
initialContentWidth = max(260, parameterScrollPanel.Position(3) - 18);

% The content panel gets that fixed size. Because it is taller than the
% visible area, the scroll panel shows a vertical scrollbar for it.
parameterContentPanel = uipanel(parameterScrollPanel, ...
    'BorderType', 'none', ...
    'Units', 'pixels', ...
    'Position', [1, 1, initialContentWidth, totalContentHeight], ...
    'Tag', 'bone_surface_review_parameter_content_panel');

% Inside it, a one-column grid stacks the group panels, each row exactly as
% tall as its panel.
contentGrid = uigridlayout(parameterContentPanel, [numberOfGroups, 1], ...
    'RowHeight', num2cell(groupPanelHeights), ...
    'Padding', [0, 0, 0, 0], ...
    'RowSpacing', outerGroupSpacing);

% Now each group's panel is filled with its settings.
for groupIndex = 1:numberOfGroups
    % The group's settings are picked out of the display table.
    currentGroupName = groupNames(groupIndex);
    currentGroupRows = parameterDisplayData.Group == currentGroupName;
    currentGroupData = parameterDisplayData(currentGroupRows, :);
    numberOfGroupParameters = height(currentGroupData);

    % The group gets a bold titled panel in its row of the stack.
    groupPanel = uipanel(contentGrid, ...
        'Title', char(currentGroupName), ...
        'FontWeight', 'bold', ...
        'Tag', 'bone_surface_review_parameter_group_panel');
    groupPanel.Layout.Row    = groupIndex;
    groupPanel.Layout.Column = 1;

    % Inside the panel, each setting takes two grid rows: name and value
    % first, then its description directly below.
    groupRowHeights = repmat({parameterRowHeight, descriptionRowHeight}, 1, numberOfGroupParameters);
    groupGrid = uigridlayout(groupPanel, [2 * numberOfGroupParameters, 2], ...
        'RowHeight', groupRowHeights, ...
        'ColumnWidth', {'1x', 100}, ...
        'Padding', [8, 6, 8, 6], ...
        'RowSpacing', innerRowSpacing, ...
        'ColumnSpacing', 8);

    % Each setting then fills its two rows.
    for parameterIndex = 1:numberOfGroupParameters
        % Setting k uses grid row 2k-1 for name and value, and 2k for the
        % description.
        valueRow = 2 * parameterIndex - 1;
        descriptionRow = valueRow + 1;

        % The bold setting name sits on the left.
        parameterLabel = uilabel(groupGrid, ...
            'Text', char(currentGroupData.Parameter(parameterIndex)), ...
            'FontWeight', 'bold', ...
            'Tag', 'bone_surface_review_parameter_name_label');
        parameterLabel.Layout.Row    = valueRow;
        parameterLabel.Layout.Column = 1;

        % The value sits on the right in a disabled field, which MATLAB draws
        % gray, so it is clear the settings cannot be changed here.
        valueField = uieditfield(groupGrid, 'text', ...
            'Value', char(currentGroupData.Value(parameterIndex)), ...
            'Editable', 'off', ...
            'Enable', 'off', ...
            'HorizontalAlignment', 'center', ...
            'Tag', 'bone_surface_review_parameter_value_field');
        valueField.Layout.Row    = valueRow;
        valueField.Layout.Column = 2;

        % The description spans both columns below, wrapped and in gray.
        descriptionLabel = uilabel(groupGrid, ...
            'Text', char(currentGroupData.Description(parameterIndex)), ...
            'WordWrap', 'on', ...
            'VerticalAlignment', 'top', ...
            'FontColor', [0.32, 0.32, 0.32], ...
            'Tag', 'bone_surface_review_parameter_description_label');
        descriptionLabel.Layout.Row    = descriptionRow;
        descriptionLabel.Layout.Column = [1, 2];
    end
end
end


function [groupNames, parameterNames, valueTexts, descriptions] = flattenParameterStruct(parameterStruct, parentPath)
%FLATTENPARAMETERSTRUCT Recursively collect configuration leaf values.
% The function walks the settings in their JSON order. Because it simply
% visits every field, settings added to the JSON later show up in the
% window automatically.
%
% Inputs:
%   parameterStruct : Scalar configuration struct at the current hierarchy.
%   parentPath      : Dot-separated path of its parent group.
%
% Outputs:
%   groupNames      : String vector of readable algorithm group names.
%   parameterNames  : String vector of readable parameter names.
%   valueTexts      : String vector of compact formatted values.
%   descriptions    : String vector explaining each parameter's purpose.

% The four output columns start empty and grow one setting at a time.
groupNames     = strings(0, 1);
parameterNames = strings(0, 1);
valueTexts     = strings(0, 1);
descriptions   = strings(0, 1);

% Every field at this level is visited in order.
fieldNames = fieldnames(parameterStruct);
for fieldIndex = 1:numel(fieldNames)
    % The field's full dotted path (for example 'imageEvidence.weights.shadow')
    % is built from its parent's path.
    currentFieldName = fieldNames{fieldIndex};
    if isempty(parentPath)
        currentPath = currentFieldName;
    else
        currentPath = [parentPath, '.', currentFieldName];
    end

    % A nested struct is a sub-group, so the function calls itself on it and
    % appends everything found inside.
    currentValue = parameterStruct.(currentFieldName);
    if isstruct(currentValue) && isscalar(currentValue)
        [childGroups, childNames, childValues, childDescriptions] = flattenParameterStruct(currentValue, currentPath);
        groupNames     = [groupNames; childGroups]; %#ok<AGROW>
        parameterNames = [parameterNames; childNames]; %#ok<AGROW>
        valueTexts     = [valueTexts; childValues]; %#ok<AGROW>
        descriptions   = [descriptions; childDescriptions]; %#ok<AGROW>
        continue;
    end

    % Anything else is an actual setting. It gets its readable labels and
    % formatted value, and becomes one new row.
    [groupName, parameterName, description] = describeExtractionParameter(currentPath);
    groupNames(end + 1, 1)     = groupName; %#ok<AGROW>
    parameterNames(end + 1, 1) = parameterName; %#ok<AGROW>
    valueTexts(end + 1, 1)     = formatParameterValue(currentValue); %#ok<AGROW>
    descriptions(end + 1, 1)   = description; %#ok<AGROW>
end
end


function [groupName, parameterName, description] = describeExtractionParameter(parameterPath)
%DESCRIBEEXTRACTIONPARAMETER Provide readable JSON labels and short help.
% Every known setting has a hand-written name (with units) and a short,
% beginner-friendly description. A setting this list does not know yet is
% still shown, with a name built from its key and a generic description.
%
% Inputs:
%   parameterPath : Dot-separated path of one JSON leaf value.
%
% Outputs:
%   groupName     : Readable algorithm-stage name.
%   parameterName : Readable setting name including units where applicable.
%   description   : Short statement of what the setting controls.

% The stage name comes from the first part of the path and a fallback
% setting name from the last part. The description starts generic, so an
% unknown setting still gets sensible text.
pathParts = strsplit(parameterPath, '.');
groupName = makeFriendlyGroupName(pathParts{1});
parameterName = makeFriendlyParameterName(pathParts{end});
description = "Additional setting loaded from the JSON file.";

% For known settings, the fallback is replaced by a hand-written name and a
% description of what the setting does. The cases follow the order of the
% pipeline stages.
switch parameterPath
    % Image evidence: how strongly each pixel looks like a bone echo.
    case 'imageEvidence.gaussianSigmaMm'
        parameterName = "Gaussian sigma (mm)";
        description = "Smooths small image noise before evidence is measured, reducing unstable responses from isolated bright pixels.";
    case 'imageEvidence.ridgeSigmaMm'
        parameterName = "Ridge sigma (mm)";
        description = "Sets the physical scale used to emphasize thin, ridge-like echoes that may represent a bone surface.";
    case 'imageEvidence.gradientSearchMarginMm'
        parameterName = "Gradient margin (mm)";
        description = "Defines how far around each segmentation candidate the algorithm may search for the strongest reflection edge.";
    case 'imageEvidence.shadowStartMm'
        parameterName = "Shadow start (mm)";
        description = "Moves the start of shadow measurement below the candidate so the bright bone echo itself is not treated as shadow.";
    case 'imageEvidence.shadowLengthMm'
        parameterName = "Shadow length (mm)";
        description = "Sets how much tissue below a candidate is inspected for the dark acoustic shadow expected behind bone.";
    case 'imageEvidence.normalizationPercentiles'
        parameterName = "Normalization percentiles";
        description = "Uses these low and high image percentiles as robust intensity limits before reflection evidence is compared.";
    case 'imageEvidence.fallbackConfidenceScale'
        parameterName = "Fallback confidence scale";
        description = "Reduces the confidence of weak candidates that remain available only as a fallback for continuous tracing.";
    case 'imageEvidence.weights.position'
        parameterName = "Position weight";
        description = "Controls how strongly the probe-facing location of a candidate contributes to its combined evidence score.";
    case 'imageEvidence.weights.reflection'
        parameterName = "Reflection weight";
        description = "Controls how strongly a bright ultrasound reflection contributes to the combined evidence score.";
    case 'imageEvidence.weights.shadow'
        parameterName = "Shadow weight";
        description = "Controls how strongly a dark region below the candidate contributes to the combined evidence score.";
    % Surface tracing: how the evidence is linked into a continuous surface.
    case 'surfaceTracing.evidenceThreshold'
        parameterName = "Evidence threshold";
        description = "Separates strong candidates from weak fallback candidates before the continuous surface path is traced.";
    case 'surfaceTracing.smoothnessWeight'
        parameterName = "Smoothness weight";
        description = "Penalizes sudden depth changes between neighboring image columns so the traced surface stays anatomically plausible.";
    case 'surfaceTracing.minimumObservedSegmentLengthMm'
        parameterName = "Minimum segment length (mm)";
        description = "Rejects observed surface segments shorter than this physical length because they are more likely to be noise.";
    case 'surfaceTracing.minimumMeanSegmentConfidence'
        parameterName = "Minimum mean confidence";
        description = "Rejects a traced segment when its average image-evidence confidence falls below this value.";
    % Gap interpolation: when and how short gaps between segments are filled.
    case 'gapInterpolation.maximumGapMm'
        parameterName = "Maximum gap (mm)";
        description = "Allows interpolation only when the missing distance between two observed surface segments is no larger than this.";
    case 'gapInterpolation.method'
        parameterName = "Interpolation method";
        description = "Selects the curve-fitting method used to estimate surface positions inside an accepted short gap.";
    % Regularization: the final smoothing of the traced surface.
    case 'regularization.enabled'
        parameterName = "Enabled";
        description = "Determines whether the raw traced surface is refined to reduce small, implausible curvature changes.";
    case 'regularization.halfResponseWavelengthMm'
        parameterName = "Half-response wavelength (mm)";
        description = "Sets the curve wavelength where regularization has half strength, linking smoothing to physical anatomy size.";
    case 'regularization.huberDeltaMm'
        parameterName = "Huber delta (mm)";
        description = "Sets the displacement where robust fitting becomes less sensitive to large residuals and possible outliers.";
    case 'regularization.maximumDisplacementMm'
        parameterName = "Maximum displacement (mm)";
        description = "Limits how far regularization may move a point away from the raw image-supported surface.";
    case 'regularization.minimumDataWeight'
        parameterName = "Minimum data weight";
        description = "Keeps even low-confidence observed points connected to their image evidence during regularization.";
    case 'regularization.maximumIterations'
        parameterName = "Maximum iterations";
        description = "Stops the regularization solver after this many refinement steps if convergence has not happened sooner.";
    case 'regularization.convergenceMm'
        parameterName = "Convergence (mm)";
        description = "Stops regularization when the change between successive surface estimates is smaller than this distance.";
end
end


function groupName = makeFriendlyGroupName(rawGroupName)
%MAKEFRIENDLYGROUPNAME Convert a JSON group key into a display label.
% The four known stages get fixed, consistent names. Any other group name
% is split from camelCase into words, so a new stage is still readable.
%
% Inputs:
%   rawGroupName : Top-level JSON group field name.
%
% Outputs:
%   groupName    : Readable string used in the parameter table.

switch rawGroupName
    % Each known stage maps to its fixed display name.
    case 'imageEvidence'
        groupName = "Image evidence";
    case 'surfaceTracing'
        groupName = "Surface tracing";
    case 'gapInterpolation'
        groupName = "Gap interpolation";
    case 'regularization'
        groupName = "Regularization";
    otherwise
        % An unknown stage falls back to the generic camelCase splitter.
        groupName = makeFriendlyParameterName(rawGroupName);
end
end


function parameterName = makeFriendlyParameterName(rawParameterName)
%MAKEFRIENDLYPARAMETERNAME Split a camel-case JSON key for fallback display.
% A newly added setting has no hand-written name yet, so its JSON key is
% turned into readable words until a proper entry is added to the mapping.
%
% Inputs:
%   rawParameterName : JSON field name at a configuration leaf.
%
% Outputs:
%   parameterName    : Readable string with spaces between words.

% A space goes before every capital that follows a lower-case letter or a
% digit ('minimumDataWeight' becomes 'minimum Data Weight'), and the first
% letter is capitalized.
spacedName = regexprep(rawParameterName, '([a-z0-9])([A-Z])', '$1 $2');
parameterName = string([upper(spacedName(1)), spacedName(2:end)]);
end


function valueText = formatParameterValue(parameterValue)
%FORMATPARAMETERVALUE Convert one JSON leaf value into compact display text.
% Every kind of JSON value gets a short, stable text form, so the read-only
% fields show plain values without MATLAB's type decorations.
%
% Inputs:
%   parameterValue : One non-struct value decoded from JSON.
%
% Outputs:
%   valueText      : Scalar string used in the parameter table.

if islogical(parameterValue) && isscalar(parameterValue)
    % A switch is shown as the word true or false.
    if parameterValue
        valueText = "true";
    else
        valueText = "false";
    end
elseif isnumeric(parameterValue)
    % Numbers use up to six significant digits. A single number is shown as
    % it is, and a list is shown in brackets as [a, b, ...].
    formattedNumbers = compose('%.6g', double(parameterValue(:).'));
    if isscalar(parameterValue)
        valueText = formattedNumbers;
    else
        valueText = "[" + strjoin(formattedNumbers, ", ") + "]";
    end
elseif ischar(parameterValue) || (isstring(parameterValue) && isscalar(parameterValue))
    % Text is shown exactly as written in the JSON.
    valueText = string(parameterValue);
else
    % Any other kind of value is shown as JSON text, which works for every
    % type jsondecode can return.
    valueText = string(jsonencode(parameterValue));
end
end
