import struct
import unittest

from tools.build_npc_appearances import cache_singles, reconcile


def packet(npc, name, display, build=71139, locale=b"XMse"):
    label=name.encode("utf-8")+b"\0"
    fields=bytearray(15)
    fields[4]=len(label)
    data=bytes(fields)+label+bytes(26)+struct.pack("<IfIff",1,1.,display,1.,1.)
    return struct.pack("<4sI4sIII",b"BOMW",build,locale,688,4,0)+struct.pack("<II",npc,len(data))+data+bytes(8)


class NPCFallbackTest(unittest.TestCase):
    def test_only_single_exact_display_from_a_complete_record(self):
        source=packet(3430,"Quebrantadientes",1346)
        self.assertEqual(cache_singles(source,71139,b"XMse",{1346}),{3430:1346})
        self.assertEqual(cache_singles(source,71139,b"XMse",{99}),{})
        with self.assertRaises(ValueError):
            cache_singles(source,70862,b"XMse",{1346})
        with self.assertRaises(ValueError):
            cache_singles(source[:-12],71139,b"XMse",{1346})

    def test_conflicting_or_single_locale_observations_cannot_supply_a_fallback(self):
        self.assertEqual(reconcile({91:29,3:10},{3430:1346,91:30,8:11,3:10},
                                   {3430:1346,91:30,3:10}),{3430:1346,3:10})
