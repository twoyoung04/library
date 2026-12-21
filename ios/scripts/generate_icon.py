"""Export all icon sizes from the approved master; never redraw the logo."""
from pathlib import Path
import subprocess


if __name__ == '__main__':
    project = Path(__file__).resolve().parents[2]
    subprocess.run(['python3', str(project / 'scripts/export_brand_assets.py')], check=True)
