from pathlib import Path
import json
import shutil
import subprocess
import unittest

MODEL = Path(__file__).resolve().parents[1] / 'desktop/shell/shell/plugins/panels/cellular/Model.js'


def modem(state='registered', reason='--', sim='/org/freedesktop/ModemManager1/SIM/0', signal='62',
          tech=('lte',), operator='Vodafone UK', registration='home'):
    # The shape `mmcli -m N -J` prints: every value a string, "--" for none.
    return {'modem': {
        'generic': {'state': state, 'state-failed-reason': reason, 'sim': sim, 'power-state': 'on',
                    'signal-quality': {'value': signal, 'recent': 'yes'},
                    'access-technologies': list(tech), 'manufacturer': 'QUALCOMM INCORPORATED',
                    'model': 'MDM9625', 'own-numbers': []},
        '3gpp': {'operator-name': operator, 'operator-code': '23415', 'registration-state': registration,
                 'imei': '--'}}}


@unittest.skipUnless(shutil.which('node'), 'node is required for the cellular model')
class CellularModelTests(unittest.TestCase):
    def call(self, fn, *args):
        script = ('const m = require(process.argv[1]); const args = JSON.parse(process.argv[2]);'
                  f'process.stdout.write(JSON.stringify(m.{fn}(...args)))')
        out = subprocess.run(['node', '-e', script, str(MODEL), json.dumps(args)],
                             capture_output=True, text=True, check=True).stdout
        return json.loads(out)

    def glyphs(self):
        out = subprocess.run(['node', '-e', 'const m = require(process.argv[1]);'
                              'process.stdout.write(JSON.stringify([m.GLYPH_NO_SIM, m.GLYPH_OFF, m.GLYPH_BARS]))',
                              str(MODEL)], capture_output=True, text=True, check=True).stdout
        return json.loads(out)

    def test_the_first_modem_is_found_and_none_is_empty(self):
        listing = {'modem-list': ['/org/freedesktop/ModemManager1/Modem/0']}
        self.assertEqual(self.call('firstModem', json.dumps(listing)), '/org/freedesktop/ModemManager1/Modem/0')
        self.assertEqual(self.call('firstModem', json.dumps({'modem-list': []})), '')
        self.assertEqual(self.call('firstModem', 'not json'), '')

    def test_mmcli_dashes_read_as_empty(self):
        m = self.call('parseModem', json.dumps(modem(operator='--', sim='--')))
        self.assertEqual(m['operatorName'], '')
        self.assertEqual(m['sim'], '')
        self.assertEqual(m['signal'], 62)

    def test_a_missing_sim_is_named_and_shown(self):
        m = self.call('parseModem', json.dumps(modem(state='failed', reason='sim-missing', sim='--',
                                                     registration='--', operator='--', signal='0')))
        self.assertTrue(self.call('simMissing', m))
        no_sim, _, _ = self.glyphs()
        self.assertEqual(self.call('icon', m, True), no_sim)
        self.assertEqual(self.call('subtitleKey', m, True), 'cellular.noSim')

    def test_registered_shows_bars_by_signal_and_the_operator(self):
        _, _, bars = self.glyphs()
        for signal, expected in (('5', 0), ('25', 1), ('55', 2), ('90', 3)):
            m = self.call('parseModem', json.dumps(modem(signal=signal)))
            self.assertEqual(self.call('icon', m, True), bars[expected])
        m = self.call('parseModem', json.dumps(modem()))
        self.assertEqual(self.call('subtitleKey', m, True), '=Vodafone UK')

    def test_data_off_shows_the_crossed_signal_and_off(self):
        _, off, _ = self.glyphs()
        m = self.call('parseModem', json.dumps(modem()))
        self.assertEqual(self.call('icon', m, False), off)
        self.assertEqual(self.call('subtitleKey', m, False), 'controlCenter.off')

    def test_searching_and_no_service(self):
        searching = self.call('parseModem', json.dumps(modem(state='searching', registration='searching',
                                                             operator='--')))
        self.assertEqual(self.call('subtitleKey', searching, True), 'cellular.searching')
        idle = self.call('parseModem', json.dumps(modem(state='enabled', registration='idle', operator='--')))
        self.assertEqual(self.call('subtitleKey', idle, True), 'cellular.noService')

    def test_the_newest_technology_names_the_network(self):
        for techs, label in ((['umts', 'lte'], 'LTE'), (['hspa-plus'], 'H+'), (['gsm', 'edge'], 'E'), ([], '')):
            m = self.call('parseModem', json.dumps(modem(tech=techs)))
            self.assertEqual(self.call('technology', m), label)


if __name__ == '__main__':
    unittest.main()
