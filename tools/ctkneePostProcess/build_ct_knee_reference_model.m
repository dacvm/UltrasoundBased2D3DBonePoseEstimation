% Build the CT reference model of the knee phantom: find the optical-marker
% centres on each bone pin, turn them into pin frames (T_pin_CT), attach the
% bone meshes with their anatomical frames (T_bone_CT), and save everything
% together with a figure for visual checking.

% Start from an empty workspace and no open figures, so nothing left over
% from an earlier run can leak into the exported model or its figure.
clear;
clc;
close all;

%% LOAD AND VALIDATE THE CONFIGURATION

% Everything this tool needs is located relative to the script itself, so
% the first step is to find where the script lives. This lets a user run
% the tool from any working directory.
script_full_path = mfilename('fullpath');
if isempty(script_full_path)
    error('preprocess_markerstls:ScriptPathUnavailable', ...
          'Run build_ct_knee_reference_model.m as a complete script so its configuration file can be located.');
end
tool_directory = fileparts(script_full_path);

% From the tool folder, walk up through tools/ to the repository root. The
% tool reuses the project's shared functions from there, while its own
% configuration and outputs stay beside the tool.
tools_directory = fileparts(tool_directory);
project_directory = fileparts(tools_directory);

% Only the shared geometry and display folders are needed. The pin-frame
% builder estimateRBfrom3Points_v2 and the sphere fit live in
% functions/geometry, so they are reused rather than copied into this tool.
geometry_directory = fullfile(project_directory, 'functions', 'geometry');
display_directory = fullfile(project_directory, 'functions', 'display');
if ~isfolder(geometry_directory)
    error('preprocess_markerstls:GeometryDirectoryNotFound', ...
          'Required geometry directory not found: %s', geometry_directory);
end
if ~isfolder(display_directory)
    error('preprocess_markerstls:DisplayDirectoryNotFound', ...
          'Required display directory not found: %s', display_directory);
end

% The tool also has its own small helpers (config reading, mesh and ACS
% checks), kept in a local helpers folder next to the script.
helper_directory = fullfile(tool_directory, 'helpers');
if ~isfolder(helper_directory)
    error('preprocess_markerstls:HelperDirectoryNotFound', ...
          'Required helper directory not found: %s', helper_directory);
end

% With all three folders confirmed to exist, they are put on the path so
% every later call can find its function.
addpath(geometry_directory);
addpath(display_directory);
addpath(helper_directory);

% Now the settings can be read. The script reads the personal, git-ignored
% copy of the config, so a user's local paths never change the tracked
% template that everyone shares.
configuration_path = fullfile(tool_directory, 'configs', 'preprocess_markerstls_config.local.json');
if ~isfile(configuration_path)
    error('build_ct_knee_reference_model:LocalConfigNotFound', ...
          ['Local config not found: %s\n' ...
           'Copy configs/preprocess_markerstls_config.json to this name first.'], ...
          configuration_path);
end
configuration      = readJsonConfiguration(configuration_path);

% The raw settings are turned into checked, absolute input and output
% paths, grouped per bone pin and per bone so the femur/tibia details are
% kept in one place for the rest of the script.
[bonepin_specs, bone_specs, acs_mat_path, output_paths] = ...
    prepareConfiguration(configuration, fileparts(configuration_path));

% The user decides in the config whether this run writes the MAT file. A
% trial run can then be inspected in the figure without overwriting a
% model that later steps already depend on.
save_result = configuration.output.save_result;

% The ACS file is read before the slower mesh work starts, so a broken MAT
% file stops the run straight away with a clear message.
acs = loadAndValidateAcs(acs_mat_path);

% A few drawing and export choices rarely change between datasets, so they
% stay here in the script and the JSON only holds dataset-specific values.
bonepin_axis_scale_fraction       = 0.50;
bone_axis_scale_fraction          = 0.15;
png_resolution_dpi                = 300;

%% LOAD MARKER MESHES AND FIT THEIR SPHERES

% With the inputs ready, the first real task is to find each marker centre.
% One record per marker keeps its source, mesh, fitted sphere and centre
% together, so the pin frames and the figure later use the same data.
markerstls = struct( ...
    'name', {}, ...
    'path', {}, ...
    'mesh', {}, ...
    'sphere_radius', {}, ...
    'sphere_fit_rms', {}, ...
    'centroid', {}, ...
    'bonepin_index', {}, ...
    'marker_number', {});

% Markers are loaded pin by pin, always marker 1 to marker 4. This fixed
% order means each pin's four records sit next to each other, which the
% pin-frame step relies on, and it does not depend on how dir() sorts files.
idx_markerstl = 0;
for idx_bonepin = 1:numel(bonepin_specs)

    for current_marker_number = 1:4

        % Each marker gets the next free slot in the record list.
        idx_markerstl = idx_markerstl + 1;

        % The marker number has a fixed role in the pin frame (origin, x, y,
        % extra), so the exact file configured for that role is read and
        % checked before it is used.
        current_markerstl_path = bonepin_specs(idx_bonepin).marker_paths{current_marker_number};
        current_mesh = stlread(current_markerstl_path);
        validateStlMesh(current_mesh, current_markerstl_path);

        % The marker centre is found by fitting a sphere to all STL vertices
        % by least squares. The marker meshes are clean, complete spheres,
        % so every vertex is a useful sample. Unlike the earlier RANSAC fit
        % (pcfitsphere), this fit has no random step: the same mesh always
        % gives the same centre, and these centres agreed better with the
        % QTM-measured marker shape.
        [current_center, current_radius, current_fit_rms] = fitSphereLeastSquares(current_mesh.Points);

        % The mesh and its fit result are stored together, along with which
        % pin and marker role they belong to, for the pin frames, the
        % quality fields and the figure.
        markerstls(idx_markerstl).name = bonepin_specs(idx_bonepin).marker_names{current_marker_number};
        markerstls(idx_markerstl).path = current_markerstl_path;
        markerstls(idx_markerstl).mesh = current_mesh;
        markerstls(idx_markerstl).sphere_radius  = current_radius;
        markerstls(idx_markerstl).sphere_fit_rms = current_fit_rms;
        markerstls(idx_markerstl).centroid       = current_center;
        markerstls(idx_markerstl).bonepin_index  = idx_bonepin;
        markerstls(idx_markerstl).marker_number  = current_marker_number;
    end
end

%% CALCULATE THE FEMUR AND TIBIA BONE-PIN TRANSFORMS

% Once all marker centres are known, each pin's four centres can be turned
% into a pin frame. One exported record per pin holds its identity, marker
% provenance, fit quality and the resulting T_pin_CT.
bonepins = struct( ...
    'name', {}, ...
    'bone', {}, ...
    'place', {}, ...
    'marker_indices', {}, ...
    'marker_names', {}, ...
    'marker_paths', {}, ...
    'marker_centroids', {}, ...
    'marker_radii', {}, ...
    'marker_fit_rms', {}, ...
    'marker_fit_method', {}, ...
    'origin', {}, ...
    'base_axes', {}, ...
    'T_pin_CT', {});

% Every pin is handled the same way, so one loop builds the femur and the
% tibia pin frames in turn.
for idx_bonepin = 1:numel(bonepin_specs)

    % Because the loading loop stored markers 1 to 4 pin after pin, this
    % pin's markers are simply the next four consecutive records.
    first_marker_index = (idx_bonepin - 1) * 4 + 1;
    current_marker_indices = first_marker_index:(first_marker_index + 3);

    % The four centres are arranged as a 3-by-4 matrix in marker order and
    % turned into the pin frame: marker 1 is the origin, marker 3 sets y,
    % marker 2 fixes x within the plane, and marker 4 is only kept for checks.
    current_marker_centroids    = vertcat(markerstls(current_marker_indices).centroid).';
    current_rigidbody_transform = estimateRBfrom3Points_v2(current_marker_centroids);

    % The pin's identity and marker provenance are copied from the config,
    % so the saved record says which rigid body and which STL files it uses.
    bonepins(idx_bonepin).name  = bonepin_specs(idx_bonepin).name;
    bonepins(idx_bonepin).bone  = bonepin_specs(idx_bonepin).bone;
    bonepins(idx_bonepin).place = bonepin_specs(idx_bonepin).place;
    bonepins(idx_bonepin).marker_indices   = current_marker_indices;
    bonepins(idx_bonepin).marker_names     = bonepin_specs(idx_bonepin).marker_names;
    bonepins(idx_bonepin).marker_paths     = bonepin_specs(idx_bonepin).marker_paths;
    bonepins(idx_bonepin).marker_centroids = current_marker_centroids;

    % Next to the frame itself, the sphere-fit quality and method are kept,
    % so a later reader can tell which fit produced this file and spot a
    % badly segmented marker. The origin and axes are stored separately as
    % a convenience for plotting.
    bonepins(idx_bonepin).marker_radii      = [markerstls(current_marker_indices).sphere_radius];
    bonepins(idx_bonepin).marker_fit_rms    = [markerstls(current_marker_indices).sphere_fit_rms];
    bonepins(idx_bonepin).marker_fit_method = 'leastSquares';
    bonepins(idx_bonepin).origin            = current_rigidbody_transform(1:3, 4);
    bonepins(idx_bonepin).base_axes         = current_rigidbody_transform(1:3, 1:3);
    bonepins(idx_bonepin).T_pin_CT          = current_rigidbody_transform;
end

%% LOAD BONE MESHES AND BUILD THEIR ACS TRANSFORMS

% With the pins done, the bones themselves are added. The bones record keeps
% the same fields as before, so registration and display code that reads
% saved results keeps working unchanged.
bones = struct( ...
    'name', {}, ...
    'bone', {}, ...
    'path', {}, ...
    'mesh', {}, ...
    'T_bone_CT', {});

% The ACS file stores each bone's local axes as rows. Transposing them gives
% the project's convention of axes as columns, and the two transforms are
% stored by bone code (F, T) so each bone can look up its own below.
T_bone_CT   = struct();
T_bone_CT.F = [acs.f.R.', acs.f.origin(:); 0 0 0 1];
T_bone_CT.T = [acs.t.R.', acs.t.origin(:); 0 0 0 1];

% Each configured bone is now loaded and paired with its anatomical frame.
for idx_bone = 1:numel(bone_specs)

    % Only the configured bone mesh is read, and it is checked before use
    % so a broken STL fails here rather than later in the pipeline.
    current_bone_mesh = stlread(bone_specs(idx_bone).path);
    validateStlMesh(current_bone_mesh, bone_specs(idx_bone).path);

    % The bone code links the mesh to its ACS transform, so a code with no
    % matching transform would silently leave the bone without a frame and
    % is therefore stopped here.
    current_bone_code = bone_specs(idx_bone).bone;
    if ~isfield(T_bone_CT, current_bone_code)
        error('preprocess_markerstls:MissingBoneTransform', ...
              'No ACS transform is available for bone code "%s".', current_bone_code);
    end

    % The bone record keeps its name, code, exact source path for later
    % provenance checks, the mesh, and its anatomical frame.
    bones(idx_bone).name = bone_specs(idx_bone).name;
    bones(idx_bone).bone = current_bone_code;
    bones(idx_bone).path = bone_specs(idx_bone).path;
    bones(idx_bone).mesh = current_bone_mesh;
    bones(idx_bone).T_bone_CT = T_bone_CT.(current_bone_code);
end

%% BUILD THE FINAL MARKER, BONE-PIN, AND BONE DISPLAY

% All geometry now exists in CT coordinates, so it is drawn in one figure
% where the user can check markers, pin frames and bones together before
% trusting the exported results.
fig1 = figure('Name', 'Preprocessed Bone and Bone-Pin Setup', 'Color', 'white');
ax1 = axes('Parent', fig1);
axis(ax1, 'equal');
hold(ax1, 'on');
grid(ax1, 'on');
xlabel(ax1, 'X');
ylabel(ax1, 'Y');
zlabel(ax1, 'Z');
title(ax1, 'Marker, Bone-Pin, and Bone Coordinate Systems');

% The markers sit close together, so each one gets its own color to keep
% its mesh, fitted sphere and centre easy to tell apart.
marker_colors = lines(max(numel(markerstls), 1));

% The markers are drawn first, one at a time, each with its mesh, label,
% fitted sphere and centre.
for idx_markerstl = 1:numel(markerstls)

    % The stored STL mesh is rebuilt as a triangulation, the form trisurf
    % draws directly.
    current_mesh = markerstls(idx_markerstl).mesh;
    current_triangulation = triangulation(current_mesh.ConnectivityList, current_mesh.Points);

    % The scanned marker surface is drawn half transparent, so the fitted
    % sphere and centre drawn at the same place stay visible through it.
    trisurf(current_triangulation, ...
        'Parent', ax1, ...
        'FaceColor', marker_colors(idx_markerstl, :), ...
        'FaceAlpha', 0.45, ...
        'EdgeColor', 'none', ...
        'Tag', sprintf('plot_marker_%d_mesh', idx_markerstl));

    % The marker name is placed just beside the mesh rather than on top of
    % it, and shown as plain text so underscores in file names are not read
    % as TeX subscripts.
    current_vertices = current_triangulation.Points;
    mesh_center      = mean(current_vertices, 1);
    mesh_size        = max(current_vertices, [], 1) - min(current_vertices, [], 1);
    label_offset_x   = max(mesh_size(1) * 0.20, eps);
    text(ax1, ...
        mesh_center(1) + label_offset_x, ...
        mesh_center(2), ...
        mesh_center(3), ...
        markerstls(idx_markerstl).name, ...
        'Interpreter', 'none', ...
        'FontSize', 9, ...
        'Color', marker_colors(idx_markerstl, :), ...
        'FontWeight', 'bold', ...
        'Tag', sprintf('plot_marker_%d_label', idx_markerstl));

    % To show how well the sphere fits, a unit sphere is scaled to the
    % fitted radius, moved to the fitted centre, and drawn very faintly in a
    % lighter shade so the real mesh underneath is not hidden.
    [unit_sphere_x, unit_sphere_y, unit_sphere_z] = sphere(32);
    current_radius      = markerstls(idx_markerstl).sphere_radius;
    current_center      = markerstls(idx_markerstl).centroid;
    fitted_sphere_x     = unit_sphere_x * current_radius + current_center(1);
    fitted_sphere_y     = unit_sphere_y * current_radius + current_center(2);
    fitted_sphere_z     = unit_sphere_z * current_radius + current_center(3);
    fitted_sphere_color = marker_colors(idx_markerstl, :) * 0.35 + [1 1 1] * 0.65;
    surf(ax1, ...
        fitted_sphere_x, ...
        fitted_sphere_y, ...
        fitted_sphere_z, ...
        'FaceColor', fitted_sphere_color, ...
        'FaceAlpha', 0.18, ...
        'EdgeColor', 'none', ...
        'Tag', sprintf('plot_marker_%d_fitted_sphere', idx_markerstl));

    % Finally the fitted centre itself is marked in the marker's own color,
    % since this is the point that actually goes into the pin frame.
    plot3(ax1, ...
        markerstls(idx_markerstl).centroid(1), ...
        markerstls(idx_markerstl).centroid(2), ...
        markerstls(idx_markerstl).centroid(3), ...
        'o', ...
        'MarkerSize', 8, ...
        'MarkerFaceColor', marker_colors(idx_markerstl, :), ...
        'MarkerEdgeColor', 'k', ...
        'Tag', sprintf('plot_marker_%d_centroid', idx_markerstl));
end

% With the markers in place, each pin frame is drawn on top of them. Its
% axis length follows the pin's own marker spacing, so the axes stay
% readable whatever the size of the pin.
for idx_bonepin = 1:numel(bonepins)
    current_marker_centroids = bonepins(idx_bonepin).marker_centroids;
    current_axis_scale = max(vecnorm( ...
        current_marker_centroids - current_marker_centroids(:, 1), 2, 1)) ...
        * bonepin_axis_scale_fraction;

    % If the marker spacing gives no usable length, the axes fall back to
    % the marker radius, and as a last resort to a length of 1, so the
    % frame is always drawn.
    if isempty(current_axis_scale) || ~isfinite(current_axis_scale) || current_axis_scale <= 0
        current_marker_indices = bonepins(idx_bonepin).marker_indices;
        current_axis_scale     = mean([markerstls(current_marker_indices).sphere_radius], 'omitnan');
    end
    if isempty(current_axis_scale) || ~isfinite(current_axis_scale) || current_axis_scale <= 0
        current_axis_scale = 1;
    end

    % The frame is drawn at the pin origin with its x, y and z axes and
    % labelled with the rigid-body name used in QTM.
    display_axis_v2(ax1, ...
        bonepins(idx_bonepin).origin, ...
        bonepins(idx_bonepin).base_axes, ...
        current_axis_scale, ...
        bonepins(idx_bonepin).name, ...
        'Tag', sprintf('plot_%s_rigidbody_axis', lower(bonepins(idx_bonepin).name)), ...
        'Mode', 'default');
end

% The bones come last. Each one gets its own color so the femur and tibia
% stay distinguishable where their transparent surfaces overlap.
bone_colors = lines(max(numel(bones), 1));

% Each bone is drawn with its surface and its anatomical frame.
for idx_bone = 1:numel(bones)

    % As with the markers, the stored mesh is rebuilt as a triangulation
    % for drawing.
    current_bone_mesh = bones(idx_bone).mesh;
    current_bone_triangulation = triangulation(current_bone_mesh.ConnectivityList, current_bone_mesh.Points);

    % The bone surface is drawn transparent, because the ACS origin often
    % lies inside the bone and would otherwise be hidden.
    trisurf(current_bone_triangulation, ...
        'Parent', ax1, ...
        'FaceColor', bone_colors(idx_bone, :), ...
        'FaceAlpha', 0.35, ...
        'EdgeColor', 'none', ...
        'Tag', sprintf('plot_%s_bone_mesh', lower(bones(idx_bone).name)));

    % The ACS axis length is taken from the bone's own size rather than a
    % fixed number, so it suits any mesh size or CT unit; a length of 1 is
    % used if the size gives no usable value.
    current_bone_vertices = current_bone_triangulation.Points;
    current_bone_size     = max(current_bone_vertices, [], 1) - min(current_bone_vertices, [], 1);
    current_axis_scale    = max(current_bone_size) * bone_axis_scale_fraction;
    if isempty(current_axis_scale) || ~isfinite(current_axis_scale) || current_axis_scale <= 0
        current_axis_scale = 1;
    end

    % The anatomical frame is then drawn at its origin and labelled with
    % the bone name.
    current_bone_transform = bones(idx_bone).T_bone_CT;
    display_axis_v2(ax1, ...
        current_bone_transform(1:3, 4), ...
        current_bone_transform(1:3, 1:3), ...
        current_axis_scale, ...
        sprintf('%s ACS', bones(idx_bone).name), ...
        'Tag', sprintf('plot_%s_acs', lower(bones(idx_bone).name)), ...
        'Mode', 'default');
end

% Lighting and the camera are set only after every surface is drawn, so
% the view on screen and the exported image show the same finished scene.
camlight(ax1, 'headlight');
lighting(ax1, 'gouraud');
view(ax1, 3);
drawnow;

%% EXPORT THE RESULTS AND DISPLAY

% The figure is saved both as an editable MATLAB figure and as a
% high-resolution image, matching the display that stays open on screen.
savefig(fig1, output_paths.fig_file);
exportgraphics(fig1, output_paths.png_file, 'Resolution', png_resolution_dpi);
fprintf('Saved preprocessing display:\n');
fprintf('  FIG: %s\n', output_paths.fig_file);
fprintf('  PNG: %s\n', output_paths.png_file);

% The bones and bonepins structs always stay in the workspace, but the MAT
% file is only written when the config asks for it. Only the two public
% structs go into it, and version 7.3 is used because large meshes can
% exceed the size limit of the older MAT format.
if save_result
    save(output_paths.mat_file, 'bones', 'bonepins', '-v7.3');
    fprintf('Saved preprocessing results:\n');
    fprintf('  MAT: %s\n', output_paths.mat_file);
else
    fprintf('MAT file not saved (output.save_result is false).\n');
end
