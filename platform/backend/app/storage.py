from pathlib import Path
import shutil
from typing import BinaryIO, Optional

from .config import settings


class ObjectStorage:
    """Stores raw wafer images outside PostgreSQL/SQLite so 100k+ files never bloat the DB."""

    def __init__(self) -> None:
        self.backend = settings.storage_backend
        self.root = Path(settings.local_storage_dir).resolve()
        self.root.mkdir(parents=True, exist_ok=True)
        self._s3 = None
        if self.backend == "s3":
            import boto3

            self._s3 = boto3.client(
                "s3",
                endpoint_url=settings.s3_endpoint_url or None,
                aws_access_key_id=settings.s3_access_key or None,
                aws_secret_access_key=settings.s3_secret_key or None,
            )

    def put_bytes(self, object_key: str, data: bytes) -> int:
        if self.backend == "s3" and self._s3 is not None:
            self._s3.put_object(Bucket=settings.s3_bucket, Key=object_key, Body=data)
            return len(data)
        target = self._resolve_local(object_key)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        return len(data)

    def get_bytes(self, object_key: str) -> bytes:
        if self.backend == "s3" and self._s3 is not None:
            resp = self._s3.get_object(Bucket=settings.s3_bucket, Key=object_key)
            return resp["Body"].read()
        target = self._resolve_local(object_key)
        return target.read_bytes()

    def delete_prefix(self, prefix: str) -> None:
        if self.backend == "s3" and self._s3 is not None:
            paginator = self._s3.get_paginator("list_objects_v2")
            for page in paginator.paginate(Bucket=settings.s3_bucket, Prefix=prefix):
                objs = [{"Key": o["Key"]} for o in page.get("Contents", [])]
                if objs:
                    self._s3.delete_objects(Bucket=settings.s3_bucket, Delete={"Objects": objs})
            return
        target_dir = self._resolve_local(prefix)
        if target_dir.exists() and target_dir.is_dir():
            shutil.rmtree(target_dir, ignore_errors=True)

    def _resolve_local(self, object_key: str) -> Path:
        candidate = (self.root / object_key).resolve()
        if not str(candidate).startswith(str(self.root)):
            raise ValueError(f"Invalid object_key escapes storage root: {object_key}")
        return candidate


storage = ObjectStorage()
