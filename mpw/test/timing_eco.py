"""Regression controls for the physical ECO and fixed-pad timing diagnostics."""
import os
from pathlib import Path
import sys
import unittest
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'validation'))
from eco_project import check_masters
from io_eco import remove_buffers
from pad_arc_check import require_drive_111, specialize
from replay_eco import apply_changes


class EcoControls(unittest.TestCase):
    def test_cell_pair(self):
        with TemporaryDirectory() as directory:
            layout=Path(directory)/'trial.def'
            netlist=Path(directory)/'trial.v'
            layout.write_text('    - src\\[0\\] BUFX4_9TSVT + PLACED ( 1000 2000 ) N ;\n')
            netlist.write_text(' BUFX4_9TSVT \\src[0]  (.A(a), .Y(y));\n')
            check_masters(layout,netlist)
            with self.assertRaises(ValueError):
                apply_changes(layout.read_text(),{'src[0]':('BUFX1_9TSVT','BUFX2_9TSVT')})
            layout.write_text(apply_changes(layout.read_text(),{'src[0]':('BUFX4_9TSVT','BUFX2_9TSVT')}))
            with self.assertRaises(ValueError):
                check_masters(layout,netlist)

    def test_buffer_removal(self):
        text='''COMPONENTS 1 ;
    - b BUFX4_9TLVT + PLACED ( 100 200 ) N ;
END COMPONENTS
NETS 2 ;
    - src ( x Y ) ( b A ) + USE SIGNAL ;
    - dst ( b Y ) ( a B ) ( c S ) + USE SIGNAL ;
END NETS
END DESIGN
'''
        result=remove_buffers(text,['b'])
        self.assertIn('COMPONENTS 0 ;',result)
        self.assertIn('NETS 1 ;',result)
        self.assertIn('src ( x Y ) ( a B ) ( c S ) + USE SIGNAL',result)
        with self.assertRaises(ValueError):
            remove_buffers(text.replace('USE SIGNAL','USE CLOCK'),['b'])
        with self.assertRaises(ValueError):
            remove_buffers(text.replace('BUFX4','INVX4'),['b'])

    def test_drive_controls(self):
        records=[]
        for i in range(46):
            cell=f'\\outputs.port[{i}].pad'
            connections=[]
            for k in range(3):
                net=f'{cell}_S{k}'
                connections.append(f'.S{k}({net} )')
                records.append(f'TIEHIX1_9TSVT t{i}_{k} (.Y({net} ));')
            records.append(f'PDBSDU {cell}  ('+', '.join(connections)+');')
        text='\n'.join(records)
        self.assertEqual(require_drive_111(text),138)
        with self.assertRaises(ValueError):
            require_drive_111(text.replace('TIEHIX1','TIELOX1',1))
        with self.assertRaises(ValueError):
            require_drive_111(text+'\n'+records[0])

    @unittest.skipUnless(os.environ.get('ECC_PDK_ROOT'),'requires an installed PDK')
    def test_real_liberty(self):
        path=Path(os.environ['ECC_PDK_ROOT'])/'IP/IO/liberty/ic055l_gpio3p3v_cdg_ss_v1p08_v2p97_125c_nldm.lib'
        data=path.read_text()
        check=specialize(data)
        self.assertEqual(data.count('      timing () {')-check.count('      timing () {'),24)
        with self.assertRaises(ValueError):
            specialize(data.replace('when : "(S0&S1&S2)";', 'when : "(!S0&S1&S2)";',1))


if __name__=='__main__':
    unittest.main()
