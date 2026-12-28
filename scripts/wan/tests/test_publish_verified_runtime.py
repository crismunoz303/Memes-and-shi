import unittest
from publish_verified_runtime import read_expected, validate_assets, verify_file
from tempfile import TemporaryDirectory
from pathlib import Path
import hashlib
import copy

class TestPublicationGate(unittest.TestCase):
    def setUp(self):
        self.expected=read_expected()
        self.assets=[dict(name=n,size=x["size"],state="uploaded",digest="sha256:"+x["sha256"]) for n,x in self.expected.items()]
    def test_exact(self):
        self.assertEqual(validate_assets(self.assets,self.expected),[])
        self.assertEqual(len(self.assets),16)
    def test_extra(self):
        self.assets.append(dict(name="private-photo.jpg",size=1,state="uploaded",digest=None))
        with self.assertRaises(RuntimeError): validate_assets(self.assets,self.expected)
    def test_missing_and_duplicate(self):
        with self.assertRaises(RuntimeError): validate_assets(self.assets[:-1],self.expected)
        with self.assertRaises(RuntimeError): validate_assets(self.assets+[self.assets[0]],self.expected)
    def test_wrong_bytes(self):
        for key,value in [("size",0),("digest","sha256:"+"0"*64),("state","starter")]:
            with self.subTest(key=key):
                assets=copy.deepcopy(self.assets);assets[0][key]=value
                with self.assertRaises(RuntimeError): validate_assets(assets,self.expected)
    def test_absent_digest_requires_byte_comparison(self):
        self.assets[0]["digest"]=None
        self.assertEqual(validate_assets(self.assets,self.expected),[self.assets[0]["name"]])
        with TemporaryDirectory() as tmp:
            f=Path(tmp)/"sample";f.write_bytes(b"verified")
            record=dict(path="sample",size=8,sha256=hashlib.sha256(b"verified").hexdigest())
            verify_file(f,record)
            f.write_bytes(b"modified")
            with self.assertRaises(RuntimeError): verify_file(f,record)
if __name__=="__main__": unittest.main()
