function printRigidBodyQualitySummary(groupNames, groupRowQualities, groupBodyNames, qualityRule)
%PRINTRIGIDBODYQUALITYSUMMARY Print how many CSV rows the QTM quality rule flagged.
% The quality rule only labels rows; it never removes them. This table shows,
% after every run, what the rule did per source folder: how many rows it
% flagged, by which rule, and which marker or body caused it most often.
% That way a flagged dataset can be understood without opening the browser.
%
% Inputs:
%   groupNames        - 1xG cell of source-folder names, e.g. 'femur_lateral'.
%   groupRowQualities - 1xG cell. Cell g is a 1xR cell holding the result of
%                       checkRigidBodyQuality for every CSV row in folder g.
%   groupBodyNames    - 1xG cell. Cell g lists the bodies that folder's
%                       results depend on (ref, probe and that bone's pin).
%                       Only their problems are counted.
%   qualityRule       - Struct with maxMarkerResidualMm and maxBodyResidualMm.
%
% This function has no output; it prints to the command window.

% The table opens with the limits it applied, so the printed counts can
% always be read together with the rule that produced them.
fprintf('\nQTM quality check (marker residual > %.2f mm or body residual > %.2f mm fails):\n', ...
    qualityRule.maxMarkerResidualMm, qualityRule.maxBodyResidualMm);
fprintf('  %-18s %5s %8s %7s %6s %8s   %s\n', ...
    'group', 'rows', 'flagged', 'marker', 'body', 'missing', 'most frequent cause');

% Each source folder gets one line of the table, built from its own rows.
for groupIndex = 1:numel(groupNames)
    rowQualities = groupRowQualities{groupIndex};
    numberOfRows = numel(rowQualities);

    % The counters start at zero and the causes list starts empty; both are
    % filled while the folder's rows are visited below.
    rowsFlagged = 0;
    rowsMarkerRule = 0;
    rowsBodyRule = 0;
    rowsMissing = 0;
    allCauses = strings(1, 0);

    % For every row, keep only the problems of the bodies this folder's
    % results depend on, just as their labels do. A clean row adds nothing.
    for rowIndex = 1:numberOfRows
        bodyResults = rowQualities{rowIndex};
        isRelevant  = ismember({bodyResults.bodyName}, groupBodyNames{groupIndex});
        rowIssues   = [bodyResults(isRelevant).issues];
        if isempty(rowIssues)
            continue;
        end

        % A flagged row counts once per rule, even when several of its markers
        % fail that rule, so each column reads as "rows that broke this rule".
        % Every problem is also remembered by source and kind for the cause
        % column.
        issueKinds = [rowIssues.kind];
        rowsFlagged    = rowsFlagged + 1;
        rowsMarkerRule = rowsMarkerRule + any(issueKinds == "markerResidual");
        rowsBodyRule   = rowsBodyRule + any(issueKinds == "bodyResidual");
        rowsMissing    = rowsMissing + any(issueKinds == "missing");
        allCauses      = [allCauses, [rowIssues.source] + " " + readableKind(issueKinds)]; %#ok<AGROW>
    end

    % From the remembered problems, name the cause seen most often with its
    % count, so the reader knows where to look first (for example one noisy
    % marker). A folder without problems shows a dash instead.
    mostFrequentCause = '-';
    if ~isempty(allCauses)
        % allCauses holds one text per problem found, with repeats, e.g.
        %   ["C_F_PRO_4 marker residual", "C_F_PRO_4 marker residual", "B_N_REF body residual"].
        % unique returns each different text once (uniqueCauses) and, for
        % every original entry, the number of its text in that short list
        % (causeIndices). For the example: uniqueCauses has 2 texts and
        % causeIndices is [2 2 1] (unique sorts alphabetically, so "B_N_REF"
        % comes first).
        [uniqueCauses, ~, causeIndices] = unique(allCauses);

        % accumarray adds a 1 into slot k for every entry whose number is k,
        % so it counts how often each different cause occurred. For the
        % example: causeCounts = [1; 2].
        causeCounts = accumarray(causeIndices(:), 1);

        % The largest count is the most frequent cause, and its position
        % tells which text it belongs to. For the example: 2 times
        % "C_F_PRO_4 marker residual", printed as "C_F_PRO_4 marker residual (2)".
        % On a tie, max takes the first, so the alphabetically first cause.
        [largestCount, largestIndex] = max(causeCounts);
        mostFrequentCause = sprintf('%s (%d)', uniqueCauses(largestIndex), largestCount);
    end

    % With the counts complete, the folder's line is printed under the header.
    fprintf('  %-18s %5d %8d %7d %6d %8d   %s\n', groupNames{groupIndex}, ...
        numberOfRows, rowsFlagged, rowsMarkerRule, rowsBodyRule, rowsMissing, mostFrequentCause);
end

% A closing note reminds the reader that the counts describe labels, not
% removed data.
fprintf('  Flagged rows are kept and labelled in the quality field, not removed.\n');
end


function kindTexts = readableKind(issueKinds)
%READABLEKIND Turn issue kinds into the words used in the printed table.
% Input: issueKinds - string array of "markerResidual", "bodyResidual", "missing".
% Output: kindTexts - string array of the same size, e.g. "marker residual".

% The internal kind names are compact for comparing in code, but the table is
% read by people, so each one is swapped for plain words.
kindTexts = replace(issueKinds, ["markerResidual", "bodyResidual", "missing"], ...
    ["marker residual", "body residual", "not tracked"]);
end
