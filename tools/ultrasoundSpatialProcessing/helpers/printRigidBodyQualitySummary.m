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

fprintf('\nQTM quality check (marker residual > %.2f mm or body residual > %.2f mm fails):\n', ...
    qualityRule.maxMarkerResidualMm, qualityRule.maxBodyResidualMm);
fprintf('  %-18s %5s %8s %7s %6s %8s   %s\n', ...
    'group', 'rows', 'flagged', 'marker', 'body', 'missing', 'most frequent cause');

for groupIndex = 1:numel(groupNames)
    rowQualities = groupRowQualities{groupIndex};
    numberOfRows = numel(rowQualities);

    % Count rows per rule. A row counts once per rule, even when several of
    % its markers fail that rule.
    rowsFlagged = 0;
    rowsMarkerRule = 0;
    rowsBodyRule = 0;
    rowsMissing = 0;
    allCauses = strings(1, 0);
    for rowIndex = 1:numberOfRows
        bodyResults = rowQualities{rowIndex};
        isRelevant  = ismember({bodyResults.bodyName}, groupBodyNames{groupIndex});
        rowIssues   = [bodyResults(isRelevant).issues];
        if isempty(rowIssues)
            continue;
        end
        issueKinds = [rowIssues.kind];
        rowsFlagged    = rowsFlagged + 1;
        rowsMarkerRule = rowsMarkerRule + any(issueKinds == "markerResidual");
        rowsBodyRule   = rowsBodyRule + any(issueKinds == "bodyResidual");
        rowsMissing    = rowsMissing + any(issueKinds == "missing");
        allCauses      = [allCauses, [rowIssues.source] + " " + readableKind(issueKinds)]; %#ok<AGROW>
    end

    % Name the cause seen most often, with its count, so the reader knows
    % where to look first (for example one noisy marker).
    mostFrequentCause = '-';
    if ~isempty(allCauses)
        [uniqueCauses, ~, causeIndices] = unique(allCauses);
        causeCounts = accumarray(causeIndices(:), 1);
        [largestCount, largestIndex] = max(causeCounts);
        mostFrequentCause = sprintf('%s (%d)', uniqueCauses(largestIndex), largestCount);
    end

    fprintf('  %-18s %5d %8d %7d %6d %8d   %s\n', groupNames{groupIndex}, ...
        numberOfRows, rowsFlagged, rowsMarkerRule, rowsBodyRule, rowsMissing, mostFrequentCause);
end
fprintf('  Flagged rows are kept and labelled in the quality field, not removed.\n');
end


function kindTexts = readableKind(issueKinds)
%READABLEKIND Turn issue kinds into the words used in the printed table.
% Input: issueKinds - string array of "markerResidual", "bodyResidual", "missing".
% Output: kindTexts - string array of the same size, e.g. "marker residual".

kindTexts = replace(issueKinds, ["markerResidual", "bodyResidual", "missing"], ...
    ["marker residual", "body residual", "not tracked"]);
end
