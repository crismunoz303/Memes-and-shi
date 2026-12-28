import hashlib
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch
from package_runtime_shards import zip_file, publish_to_draft

class PackagingTests(unittest.TestCase):
    def test_deterministic_zip_retries(self):
        with tempfile.TemporaryDirectory() as t:
            root=Path(t); data=root/'weights.bin'; data.write_bytes(bytes(range(256))*100)
            for name in ['a.zip','b.zip']:
                with zipfile.ZipFile(root/name,'x') as z: zip_file(z,data,'model/weights.bin')
                data.touch()
            self.assertEqual((root/'a.zip').read_bytes(),(root/'b.zip').read_bytes())
            with zipfile.ZipFile(root/'a.zip') as z: self.assertEqual(z.read('model/weights.bin'),data.read_bytes())

    def test_existing_verified_asset_reused_and_mismatch_refused(self):
        with tempfile.TemporaryDirectory() as t:
            file=Path(t)/'test.zip'; file.write_bytes(b'actual runtime bytes')
            digest='sha256:'+hashlib.sha256(file.read_bytes()).hexdigest()
            asset={'name':file.name,'size':file.stat().st_size,'digest':digest}
            with patch('package_runtime_shards.draft',return_value={'assets':[asset]}), patch('package_runtime_shards.gh') as gh:
                publish_to_draft(file,'example/test','draft'); gh.assert_not_called()
                asset['digest']='sha256:'+'0'*64
                with self.assertRaisesRegex(ValueError,'digest mismatch'): publish_to_draft(file,'example/test','draft')
                gh.assert_not_called()

    def test_missing_digest_requires_actual_bytes(self):
        with tempfile.TemporaryDirectory() as t:
            file=Path(t)/'test.zip'; file.write_bytes(b'exact bytes')
            asset={'name':file.name,'size':file.stat().st_size}
            def fetch(*args): (Path(args[-1])/file.name).write_bytes(b'other bytes')
            with patch('package_runtime_shards.draft',return_value={'assets':[asset]}),patch('package_runtime_shards.gh',side_effect=fetch):
                with self.assertRaisesRegex(ValueError,'bytes mismatch'): publish_to_draft(file,'example/test','draft')

if __name__=='__main__': unittest.main()
