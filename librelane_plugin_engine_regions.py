"""
LibreLane plugin: keep each engine's logic next to its own program-memory SRAM.

Project.EngineRegions runs just before global placement. It finds the cells of
each engine (from the RTL names the synthesized nets keep, spread to the
generated cells by majority vote) and gives each engine a placement region:
the core column above its SRAM. Project.ClearEngineRegions runs right after
global placement and removes the regions again. OpenROAD treats regions as
fences, and the resizer does not put the buffers it adds into a region, so the
regions must not stay for repair, clock-tree synthesis or detailed placement.
See odb_engine_regions.py.

LibreLane loads this file automatically (librelane_plugin_* in the directory it
runs in). The "meta" block in src/config.json inserts both steps.
"""
import os
from decimal import Decimal

from librelane.config import Variable
from librelane.steps import Step
from librelane.steps.odb import OdbpyStep

HERE = os.path.dirname(os.path.abspath(__file__))


@Step.factory.register()
class EngineRegions(OdbpyStep):
    id = "Project.EngineRegions"
    name = "Engine Placement Regions"

    config_vars = [
        Variable("ENGINE_REGION_UTIL", Decimal, "Cell utilisation of each engine's region during global placement (below PL_TARGET_DENSITY_PCT).", default=Decimal("0.36")),
        Variable("ENGINE_REGION_HUB_WIDTH", Decimal, "Width of a region centred at the top of the core for the top-level hub cells; 0 for none.", units="µm", default=Decimal("0")),
        Variable("ENGINE_REGION_TOP_RESERVE", Decimal, "Minimum height of the band along the top edge (Tiny Tapeout pins) left to the top-level logic.", units="µm", default=Decimal("60")),
    ]

    def get_script_path(self):
        return os.path.join(HERE, "odb_engine_regions.py")

    def get_subcommand(self):
        return ["create"]

    def get_command(self):
        return super().get_command() + [
            "--util", str(self.config["ENGINE_REGION_UTIL"]),
            "--top-reserve-um", str(self.config["ENGINE_REGION_TOP_RESERVE"]),
            "--hub-width-um", str(self.config["ENGINE_REGION_HUB_WIDTH"]),
        ]


@Step.factory.register()
class ClearEngineRegions(OdbpyStep):
    id = "Project.ClearEngineRegions"
    name = "Remove Engine Placement Regions"

    def get_script_path(self):
        return os.path.join(HERE, "odb_engine_regions.py")

    def get_subcommand(self):
        return ["clear"]
