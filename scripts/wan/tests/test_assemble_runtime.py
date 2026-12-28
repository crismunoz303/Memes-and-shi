import hashlib
import json
from pathlib import Path
import stat
import sys
import tempfile
import unittest
import warnings
import zipfile

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import assemble_runtime as a

class AssembleTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.root=Path(self.tmp.name)
        self.addCleanup(self.tmp.cleanup)

    def make_zip(self, files):
        path=self.root/"input.zip"
        with zipfile.ZipFile(path,"w") as z:
            for name,data in files:
                z.writestr(name,data)
        return path

    def test_bad_path(self):
        for name in ("../x","a/../x","/x","a\\x","C:/x","a//x"):
            with self.subTest(name=name):
                p=self.make_zip([(name,b"x")])
                with zipfile.ZipFile(p) as z,self.assertRaises(ValueError):
                    a.safe_members(z)

    def test_duplicate_and_symlink(self):
        with warnings.catch_warnings():
            warnings.simplefilter("ignore",UserWarning)
            p=self.make_zip([("a",b"x"),("a",b"y")])
        with zipfile.ZipFile(p) as z,self.assertRaises(ValueError):
            a.safe_members(z)
        link=zipfile.ZipInfo("link")
        link.create_system=3
        link.external_attr=(stat.S_IFLNK|0o777)<<16
        p=self.make_zip([(link,b"/tmp/target")])
        with zipfile.ZipFile(p) as z,self.assertRaises(ValueError):
            a.safe_members(z)

    def test_archive_hash_before_extraction(self):
        p=self.make_zip([("dummy",b"x")])
        output=self.root/"output"
        output.mkdir()
        with self.assertRaisesRegex(ValueError,"Artifact hash mismatch"):
            a.process_archive(p,{"sha256":"0"*64},output,{})
        self.assertEqual(list(output.iterdir()),[])

    def test_t5_report_required(self):
        prefix=a.T5_PREFIX
        p=self.make_zip([(prefix+"T5Layer00.build.json",b"{}")])
        output=self.root/"output";output.mkdir()
        with self.assertRaisesRegex(ValueError,"Unverified T5"):
            a.process_archive(p,dict(kind="t5",name=p.name,start=0,end=0,sha256=a.sha256(p)),output,{})
        self.assertFalse((output/"T5Layer00.mlmodelc").exists())

    def test_compiler_only_t5_layout(self):
        prefix=a.T5_ALTERNATE_PREFIX
        name="T5Layer21"
        report=dict(all_int8_identical=True,all_scales_carry_s=True,vector_post_mul_for_rescaled=True)
        checkpoint=dict(layer=21,prompts=list(range(34)))
        p=self.make_zip([(prefix+name+".build.json",json.dumps(report)),
                         (prefix+name+".mlmodelc/model.mil",b"model"),
                         (prefix+name+".mlmodelc/weights/weight.bin",b"weights"),
                         ("prior/upstream/verified-checkpoint/checkpoint.json",json.dumps(checkpoint))])
        output=self.root/"output";output.mkdir()
        a.process_archive(p,dict(kind="t5",name=p.name,start=21,end=21,sha256=a.sha256(p)),output,{})
        self.assertEqual((output/name).with_suffix(".mlmodelc").joinpath("model.mil").read_bytes(),b"model")

    def test_compiler_only_final_layout(self):
        prefix=a.T5_ALTERNATE_PREFIX
        report=dict(prompt_count=34,max_relative_error=0.00000008,weight_bytes=8192)
        p=self.make_zip([(prefix+"T5Final.build.json",json.dumps(report)),
                         (prefix+"T5Final.mlmodelc/model.mil",b"model"),
                         (prefix+"T5Final.mlmodelc/weights/weight.bin",b"weights"),
                         (prefix+"t5_encoder.json",b"{}")])
        output=self.root/"output";output.mkdir()
        a.process_archive(p,dict(kind="final",name=p.name,sha256=a.sha256(p)),output,{})
        self.assertEqual((output/"T5Final.mlmodelc/model.mil").read_bytes(),b"model")

    def test_ambiguous_t5_layout_rejected(self):
        name="T5Layer21.build.json"
        p=self.make_zip([(a.T5_PREFIX+name,b"{}"),(a.T5_ALTERNATE_PREFIX+name,b"{}")])
        with zipfile.ZipFile(p) as z,self.assertRaisesRegex(ValueError,"ambiguous"):
            a.t5_prefix(a.safe_members(z),name)

    def test_exact_model_inventory(self):
        name="Block00.mlmodelc"
        prefix=a.BLOCK_PREFIX
        p=self.make_zip([(prefix+name+"/model.mil",b"model"),(prefix+name+"/weights/weight.bin",b"weights")])
        output=self.root/"output";output.mkdir()
        expected={name+"/model.mil":dict(size=5,sha256=hashlib.sha256(b"model").hexdigest())}
        with zipfile.ZipFile(p) as z,self.assertRaisesRegex(ValueError,"Inventory mismatch"):
            a.install_one(z,a.safe_members(z),prefix,name,output,expected)
        self.assertFalse((output/name).exists())

    def test_complete_model_inventory_copy(self):
        name="Block00.mlmodelc"
        prefix=a.BLOCK_PREFIX
        contents={name+"/model.mil":b"model",name+"/weights/weight.bin":b"weights"}
        p=self.make_zip([(prefix+k,v) for k,v in contents.items()])
        output=self.root/"output";output.mkdir()
        expected={k:dict(size=len(v),sha256=hashlib.sha256(v).hexdigest()) for k,v in contents.items()}
        with zipfile.ZipFile(p) as z:
            a.install_one(z,a.safe_members(z),prefix,name,output,expected)
            for k,v in contents.items():
                self.assertEqual((output/k).read_bytes(),v)
            with self.assertRaisesRegex(ValueError,"Duplicate installed resource"):
                a.install_one(z,a.safe_members(z),prefix,name,output,expected)

if __name__=="__main__":
    unittest.main()
