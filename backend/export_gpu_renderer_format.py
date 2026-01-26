#!/usr/bin/env python3
"""
Export maze data in the format expected by the GPU renderer.

Converts from TypeScript PathMap format to Rust MazeData format.

TypeScript PathMap (input):
{
  "cells": [
    {
      "position": { "row": 0, "col": 0, "x": 10.5, "y": 20.3 },
      "linearId": 1,
      "openPaths": [1, 2],  // directions with connections
      "referenceVertex": { "x": 15.2, "y": 24.8 }  // 30° vertex
    }
  ],
  "edges": [{ "from": 1, "to": 2, "weight": 1 }],
  "dimensions": { "rows": 7, "cols": 30, "hexWidth": 44, "hexHeight": 50.8 },
  "components": [{"1": ["2", "3"], "2": ["1"]}]  // optional adjacency lists
}

Rust MazeData (output):
{
  "hexagons": [
    {
      "id": "1",
      "q": 0, "r": 0, "s": 0,
      "center": {"x": 10.5, "y": 20.3, "z": 0.0},
      "isWall": false,
      "vertices": [...]  // 6 vertices derived from referenceVertex
    }
  ],
  "graph": [[adjacency matrix]],
  "solution": ["1", "2", "3"],
  "dimensions": {"width": 30, "height": 7, "rows": 7, "cols": 30}
}
"""

import json
import sys
import math
from typing import Dict, List, Any, Optional, Set


def normalize_coordinates(hexagons: list[dict], target_size: float = 4.0) -> list[dict]:
    """
    Normalize hexagon coordinates to fit within a centered viewing area.

    The GPU renderer uses 3D coordinates where:
    - X = horizontal
    - Y = height (vertical in 3D, the "up" direction)
    - Z = depth

    The 2D maze (TypeScript x,y) maps to the XZ plane (y=0) for proper 3D viewing:
    - TypeScript x -> 3D x
    - TypeScript y -> 3D z
    - height -> 3D y = 0

    Args:
        hexagons: List of hexagon dicts with center and vertices
        target_size: Target extent on largest axis (default 4.0 gives -2 to 2 range)

    Returns:
        Hexagons with normalized and remapped coordinates
    """
    if not hexagons:
        return hexagons

    # Find bounds (using original x,y which will become x,z)
    xs = [h["center"]["x"] for h in hexagons]
    ys = [h["center"]["y"] for h in hexagons]  # This becomes Z

    min_x, max_x = min(xs), max(xs)
    min_y, max_y = min(ys), max(ys)

    # Calculate center and scale
    center_x = (min_x + max_x) / 2
    center_y = (min_y + max_y) / 2

    range_x = max_x - min_x
    range_y = max_y - min_y
    max_range = max(range_x, range_y, 1.0)  # Avoid division by zero

    scale = target_size / max_range

    # Transform all coordinates and remap 2D -> 3D
    for h in hexagons:
        # Original 2D coords
        orig_x = h["center"]["x"]
        orig_y = h["center"]["y"]

        # Transform and remap: 2D (x,y) -> 3D (x, 0, z)
        h["center"]["x"] = (orig_x - center_x) * scale
        h["center"]["z"] = (orig_y - center_y) * scale  # 2D y becomes 3D z
        h["center"]["y"] = 0.0  # Flat on the ground plane

        # Transform vertices the same way
        for v in h["vertices"]:
            v_orig_x = v["x"]
            v_orig_y = v["y"]
            v["x"] = (v_orig_x - center_x) * scale
            v["z"] = (v_orig_y - center_y) * scale  # 2D y becomes 3D z
            v["y"] = 0.0  # Flat on the ground plane

    return hexagons


def generate_vertices_from_reference(
    center_x: float,
    center_y: float,
    ref_x: float,
    ref_y: float
) -> list[dict]:
    """
    Generate all 6 hexagon vertices from the reference vertex (30° vertex).

    The referenceVertex is the vertex at 30° from center (first vertex of pointy-top hex).
    We calculate the radius from center to reference, then generate all 6 vertices.
    """
    # Calculate radius from center to reference vertex
    dx = ref_x - center_x
    dy = ref_y - center_y
    radius = math.sqrt(dx * dx + dy * dy)

    # Calculate the angle of the reference vertex
    # For pointy-top hexagon, first vertex is at 30° (π/6)
    ref_angle = math.atan2(dy, dx)

    vertices = []
    for i in range(6):
        # Each vertex is 60° apart
        angle = ref_angle + (math.pi / 3.0) * i
        x = center_x + radius * math.cos(angle)
        y = center_y + radius * math.sin(angle)
        vertices.append({"x": x, "y": y, "z": 0.0})

    return vertices


def linear_id_to_cube_coords(linear_id: int, cols: int) -> tuple[int, int, int]:
    """
    Convert linear ID (1-based) to cube coordinates (q, r, s).

    For pointy-top hexagon with offset coordinates (odd-r offset):
    - r = row
    - q = col - (row - (row & 1)) // 2
    - s = -q - r
    """
    idx = linear_id - 1  # Convert to 0-based
    row = idx // cols
    col = idx % cols

    # Odd-r offset to cube coordinate conversion
    q = col - (row - (row & 1)) // 2
    r = row
    s = -q - r

    return q, r, s


def convert_pathmap_to_gpu_format(pathmap_data: dict) -> dict:
    """
    Convert TypeScript PathMap format to GPU renderer MazeData format.

    Uses cells array data directly instead of recalculating positions.
    """
    cells = pathmap_data.get("cells", [])
    edges = pathmap_data.get("edges", [])
    dimensions = pathmap_data.get("dimensions", {})
    components = pathmap_data.get("components", [])

    rows = dimensions.get("rows", 7)
    cols = dimensions.get("cols", 30)

    # Build set of navigable cell IDs (cells with connections)
    navigable_cell_ids: Set[str] = set()

    # From edges
    for edge in edges:
        navigable_cell_ids.add(str(edge.get("from", edge.get("from"))))
        navigable_cell_ids.add(str(edge.get("to", edge.get("to"))))

    # From components (if present)
    for component in components:
        for cell_id, neighbors in component.items():
            navigable_cell_ids.add(str(cell_id))
            for neighbor in neighbors:
                navigable_cell_ids.add(str(neighbor))

    # Require cells array
    if not cells:
        raise ValueError(
            "Missing 'cells' array in input data. "
            "Expected PathMap format with cells array from TypeScript generator."
        )

    # Build hexagons array from cells
    hexagons = []
    cell_id_to_index = {}

    for idx, cell in enumerate(cells):
        position = cell.get("position")
        if not position:
            raise ValueError(f"Cell at index {idx} missing 'position' field")

        linear_id = cell.get("linearId")
        if linear_id is None:
            raise ValueError(f"Cell at index {idx} missing 'linearId' field")

        cell_id = str(linear_id)
        open_paths = cell.get("openPaths", [])
        ref_vertex = cell.get("referenceVertex")

        if not ref_vertex or "x" not in ref_vertex or "y" not in ref_vertex:
            raise ValueError(f"Cell {cell_id} missing 'referenceVertex' with x/y coordinates")

        cell_id_to_index[cell_id] = idx

        # Get center coordinates from TypeScript data
        center_x = position.get("x", 0.0)
        center_y = position.get("y", 0.0)

        # Calculate cube coordinates
        q, r, s = linear_id_to_cube_coords(linear_id, cols)

        # Determine if wall: no openPaths means isolated/wall cell
        is_wall = len(open_paths) == 0 and cell_id not in navigable_cell_ids

        # Generate vertices from reference vertex
        vertices = generate_vertices_from_reference(
            center_x, center_y,
            ref_vertex["x"], ref_vertex["y"]
        )

        hexagons.append({
            "id": cell_id,
            "q": q,
            "r": r,
            "s": s,
            "center": {"x": center_x, "y": center_y, "z": 0.0},
            "isWall": is_wall,
            "vertices": vertices
        })

    # Sort hexagons by ID for consistent ordering
    hexagons.sort(key=lambda h: int(h["id"]))

    # Normalize coordinates to fit camera view (centered at origin, scaled to ~4 units)
    hexagons = normalize_coordinates(hexagons, target_size=4.0)

    # Rebuild index mapping after sort
    cell_id_to_index = {h["id"]: i for i, h in enumerate(hexagons)}

    # Build adjacency matrix from edges
    num_cells = len(hexagons)
    graph = [[0 for _ in range(num_cells)] for _ in range(num_cells)]

    for edge in edges:
        from_id = str(edge.get("from"))
        to_id = str(edge.get("to"))

        if from_id in cell_id_to_index and to_id in cell_id_to_index:
            from_idx = cell_id_to_index[from_id]
            to_idx = cell_id_to_index[to_id]
            graph[from_idx][to_idx] = 1
            graph[to_idx][from_idx] = 1  # Undirected

    # Build dimensions for GPU renderer
    gpu_dimensions = {
        "width": float(dimensions.get("hexWidth", cols)),
        "height": float(dimensions.get("hexHeight", rows)),
        "rows": rows,
        "cols": cols
    }

    return {
        "hexagons": hexagons,
        "graph": graph,
        "solution": None,
        "dimensions": gpu_dimensions
    }


def add_mock_solution(gpu_data: dict) -> dict:
    """Add a mock solution path for testing"""
    hexagons = gpu_data["hexagons"]

    # Only use non-wall hexagons for the solution path
    navigable_hexagons = [hex_cell for hex_cell in hexagons if not hex_cell["isWall"]]

    if len(navigable_hexagons) >= 10:
        # Create a simple path using first 10 navigable hexagons
        solution = [hex_cell["id"] for hex_cell in navigable_hexagons[:10]]
        gpu_data["solution"] = solution
    elif len(navigable_hexagons) > 0:
        # Use all available navigable hexagons if less than 10
        solution = [hex_cell["id"] for hex_cell in navigable_hexagons]
        gpu_data["solution"] = solution
    else:
        # No navigable hexagons found
        gpu_data["solution"] = []

    return gpu_data


def main():
    if len(sys.argv) < 2:
        print("Usage: python export_gpu_renderer_format.py <input_file> [output_file]")
        print("       If output_file is not provided, output goes to stdout")
        print("")
        print("Expected input: PathMap JSON from TypeScript maze generator")
        print("  Required fields: cells[], edges[], dimensions")
        print("  Optional: wrapped format with 'input' key")
        sys.exit(1)

    input_file = sys.argv[1]
    output_file = sys.argv[2] if len(sys.argv) > 2 else None

    try:
        with open(input_file, 'r') as f:
            raw_data = json.load(f)

        # Handle wrapped format (from frontend maze-solver service)
        if "input" in raw_data:
            maze_data = raw_data["input"]
            timestamp = raw_data.get("timestamp", "unknown")
            print(f"Unwrapped maze data from {timestamp}", file=sys.stderr)
        else:
            maze_data = raw_data

        # Convert to GPU renderer format
        gpu_data = convert_pathmap_to_gpu_format(maze_data)

        # Add mock solution for testing if none provided
        if gpu_data.get("solution") is None:
            gpu_data = add_mock_solution(gpu_data)

        # Report stats
        num_hexagons = len(gpu_data["hexagons"])
        num_walls = sum(1 for h in gpu_data["hexagons"] if h["isWall"])
        num_navigable = num_hexagons - num_walls
        print(f"Converted {num_hexagons} hexagons ({num_navigable} navigable, {num_walls} walls)", file=sys.stderr)

        # Output result
        gpu_json = json.dumps(gpu_data, indent=2)

        if output_file:
            with open(output_file, 'w') as f:
                f.write(gpu_json)
            print(f"Exported to {output_file}", file=sys.stderr)
        else:
            print(gpu_json)

    except ValueError as e:
        print(f"Input format error: {e}", file=sys.stderr)
        sys.exit(1)
    except Exception as e:
        print(f"Error: {e}", file=sys.stderr)
        import traceback
        traceback.print_exc()
        sys.exit(1)


if __name__ == "__main__":
    main()