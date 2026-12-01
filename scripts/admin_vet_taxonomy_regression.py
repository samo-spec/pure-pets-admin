from pathlib import Path
import subprocess
import unittest
root=Path(__file__).resolve().parents[1]
s=(root/'PurePetsAdmin/VeterinarianSection/PPVetEditorStudioScreen.swift').read_text()
class TaxonomyTests(unittest.TestCase):
    def test_no_parallel_taxonomy(self):
        self.assertNotIn('PPSpeciesItem(id: 1, nameAr:',s)
        self.assertNotIn('switch kindID',s)
        self.assertIn('mainKindsManager.mainKindsArray',s)
        self.assertIn('kind.subKindsArray',s)
        self.assertIn('kind.kindIconName',s)
    def test_gate_and_read_only_breeds(self):
        self.assertIn('PPVetSpeciesSelection.isValid',s)
        self.assertIn('sovereignBreedCatalog',s)
        self.assertIn('target.supportedKindIDs = sortedKindIDs.map',s)
        self.assertNotIn('target.supportedBreed',s)
    def test_actual_selection_logic(self):
        a=s.index('enum PPVetSpeciesSelection {')
        b=s.index('// END VET SELECTION LOGIC',a)
        code=s[a:b]+"""
var ids: Set<Int> = []
var primary = 0
PPVetSpeciesSelection.toggle(42, supportedKindIDs: &ids, primary: &primary)
precondition(ids == [42] && primary == 42)
PPVetSpeciesSelection.toggle(77, supportedKindIDs: &ids, primary: &primary)
precondition(ids == [42,77] && primary == 42)
PPVetSpeciesSelection.setPrimary(77, supportedKindIDs: ids, primary: &primary)
precondition(ids == [42,77] && primary == 77)
PPVetSpeciesSelection.setPrimary(999, supportedKindIDs: ids, primary: &primary)
precondition(primary == 77)
PPVetSpeciesSelection.toggle(77, supportedKindIDs: &ids, primary: &primary)
precondition(ids == [42] && primary == 42)
PPVetSpeciesSelection.toggle(42, supportedKindIDs: &ids, primary: &primary)
precondition(ids == [42] && primary == 42)
precondition(PPVetSpeciesSelection.isValid(ids, primary: primary, catalogIDs: [42,77]))
precondition(!PPVetSpeciesSelection.isValid(ids, primary: primary, catalogIDs: []))
precondition(!PPVetSpeciesSelection.isValid(ids, primary: 77, catalogIDs: [42,77]))
precondition(!PPVetSpeciesSelection.isValid([42,999], primary: 42, catalogIDs: [42,77]))
print("PASS 10 executable selection assertions")
"""
        subprocess.run(['swift','-'],input=code,text=True,check=True)
if __name__=='__main__': unittest.main()
