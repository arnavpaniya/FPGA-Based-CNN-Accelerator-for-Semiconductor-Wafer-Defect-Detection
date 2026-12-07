from pathlib import Path
from pydantic_settings import BaseSettings

WAFER_CLASSES = [
    "None",
    "Center",
    "Edge-Loc",
    "Edge-Ring",
    "Loc",
    "Scratch",
    "Random",
    "Donut",
    "Near-full",
]

ALLOWED_EXTENSIONS = {".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff", ".webp", ".npy"}


class Settings(BaseSettings):
    app_name: str = "FPGA CNN Accelerator"
    database_url: str = "sqlite:///./data/wafer_platform.db"
    storage_backend: str = "local"  # "local" or "s3"
    local_storage_dir: str = "./data/object_storage"
    s3_endpoint_url: str = ""
    s3_bucket: str = "wafer-datasets"
    s3_access_key: str = ""
    s3_secret_key: str = ""
    fpga_bridge_url: str = ""  # Set e.g. http://192.168.2.99:9000 when a PYNQ-Z2 board is connected
    fpga_request_timeout_s: float = 15.0
    default_batch_size: int = 64
    cors_origins: str = "*"

    class Config:
        env_prefix = "WAFER_"
        env_file = ".env"


settings = Settings()
Path(settings.local_storage_dir).mkdir(parents=True, exist_ok=True)
if settings.database_url.startswith("sqlite:///"):
    db_path = Path(settings.database_url.replace("sqlite:///", ""))
    db_path.parent.mkdir(parents=True, exist_ok=True)
