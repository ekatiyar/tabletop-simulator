"""Check generated native UI structure and fit before live TTS inspection."""
import os
from pathlib import Path
import subprocess
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
LUA = Path(os.environ.get('LUA52', str(Path(os.environ.get('TMPDIR', '/tmp')) / 'capcat-lua52/usr/bin/lua5.2')))


@unittest.skipUnless(LUA.is_file(), 'Lua 5.2 required')
class NativeXmlTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        script = """
local Exchange=dofile('exchange.lua')
local Runtime=dofile('runtime.lua')
local fixture=dofile('tests/fake_tts.lua')
local f=fixture(Exchange,Runtime)
local r=f:runtime()
for i=1,6 do r.dispatch('Blue',{type='post',kind='closed',give={immediate={},future={wood=i}},receive={immediate={},future={brick=i}}}) end
r.click({color='Red'},nil,'capcat_Red_toggle')
print('<Cases><Case name="market">'..f.xml..'</Case>')
f:click(r,'Red','New trade')
for _,when in ipairs({'immediate','future'}) do
    for _,item in ipairs({'wood','brick','sheep','wheat','ore'}) do f:add(r,'Red','give',item,1,when) end
end
for i=1,2 do f:add(r,'Red','give','wood',1,'future') end
print('<Case name="editor">'..f.xml..'</Case>')
local a=f:post(r,{wood=1},{},'future','future');f:accept(r,a)
local b=f:post(r,{ore=2},{},'future','future');f:accept(r,b)
r.diceRolled({iResult=8})
local c=f:post(r,{wood=2},{},'future','future');f:accept(r,c)
local d=f:post(r,{ore=3},{},'future','future');f:accept(r,d)
f:click(r,'Red','Market')
print('<Case name="advanced">'..f.xml..'</Case>')
f:invoke(r,'Red','capcat_Red_market_resource','1')
print('<Case name="filtered">'..f.xml..'</Case>')
f:invoke(r,'Red','capcat_Red_market_resource','0')
for i=5,6 do local id=f:post(r,{wood=i},{ore=i},'future','future');f:accept(r,id) end
f:click(r,'Red','Ledger')
print('<Case name="ledger">'..f.xml..'</Case>')
local activity=fixture(Exchange,Runtime);local ar=activity:runtime()
for i=1,5 do
    local id=ar.dispatch('Red',{type='post',kind='open_sell',bundle={immediate={},future={wood=i}}}).id
    if i<=3 then
        local l=activity:view(ar).listings[i]
        ar.dispatch('Blue',{type='bid',listing=id,revision=l.revision,fixed={immediate={},future={wood=1}},consideration={immediate={},future={ore=1}}})
    end
end
ar.click({color='Red'},nil,'capcat_Red_toggle');activity:click(ar,'Red','My activity')
print('<Case name="activity">'..activity.xml..'</Case></Cases>')
"""
        result = subprocess.run([str(LUA), '-'], input=script, text=True, cwd=ROOT, capture_output=True)
        if result.returncode:
            raise AssertionError(result.stderr + result.stdout)
        cls.cases = ET.fromstring(result.stdout)

    def case(self, name):
        return self.cases.find(f"./Case[@name='{name}']")

    def element(self, case, element_id):
        return self.case(case).find(f".//*[@id='{element_id}']")

    def test_unique_ids_and_native_scroll_and_dropdown_structure(self):
        for case in self.cases:
            ids = [e.attrib['id'] for e in case.iter() if 'id' in e.attrib]
            self.assertEqual(len(ids), len(set(ids)))
        for side in ('give', 'receive'):
            scroll = self.element('editor', f'capcat_Red_edit_{side}_scroll')
            self.assertEqual(scroll.tag, 'VerticalScrollView')
            dropdown = self.element('editor', f'capcat_Red_edit_{side}_slot_1_resource')
            self.assertEqual(dropdown.tag, 'Dropdown')
            self.assertEqual([e.text for e in dropdown], ['Wood', 'Brick', 'Sheep', 'Wheat', 'Ore'])
        self.assertEqual(self.element('editor', 'capcat_Red_edit_give_slot_12').get('active'), 'true')

    def test_component_columns_and_fixed_navigation_fit(self):
        give = self.element('editor', 'capcat_Red_edit_give')
        receive = self.element('editor', 'capcat_Red_edit_receive')
        parents = {child: parent for parent in self.case('editor').iter() for child in parent}
        sides = parents[give]
        window = self.element('editor', 'capcat_Red_window')
        inner = next(iter(window))
        left, right, *_ = map(float, inner.get('padding').split())
        self.assertLessEqual(float(give.get('minWidth')) + float(receive.get('minWidth')) + float(sides.get('spacing')),
                             float(window.get('width')) - left - right)
        component = self.element('editor', 'capcat_Red_edit_give_slot_1')
        widths = [float(child.get('preferredWidth')) for child in component]
        self.assertLessEqual(sum(widths) + (len(widths) - 1) * float(component.get('spacing')),
                             float(give.get('minWidth')) - 18)
        for case in ('market', 'editor', 'advanced'):
            nav = self.element(case, 'capcat_Red_tabs')
            self.assertEqual(nav.get('preferredHeight'), '26')
            self.assertTrue(all(b.get('preferredHeight') == '26' for b in nav))
            self.assertTrue(all(b.get('preferredWidth') == '100' for b in nav))
        self.assertEqual(self.element('advanced', 'capcat_Red_window').get('width'), '940')
        self.assertEqual(self.element('editor', 'capcat_Red_window').get('width'), '640')

    def test_native_chart_markers_fit_inside_plot_and_keep_tooltips(self):
        plot = self.element('advanced', 'capcat_Red_chart_plot')
        width, height = float(plot.get('width')), float(plot.get('height'))
        active = [e for e in plot if e.get('id', '').startswith('capcat_Red_chart_point_') and e.get('active') == 'true']
        self.assertEqual(len(active), 4)
        for point in active:
            x, y = map(float, point.get('offsetXY').split())
            self.assertGreaterEqual(x, 0)
            self.assertGreaterEqual(y, 0)
            self.assertLessEqual(x + float(point.get('width')), width)
            self.assertLessEqual(y + float(point.get('height')), height)
            self.assertIn('Roll ', point.get('tooltip'))
            self.assertIn('Future', point.get('tooltip'))

    def test_public_world_screen_fits_all_sections_and_has_only_shared_pager_callbacks(self):
        script = """
local E=dofile('exchange.lua')
local f=dofile('tests/fake_tts.lua')(E,dofile('runtime.lua'))
local screen=dofile('tests/fake_tts.lua')(E,dofile('runtime.lua'))
f.objects.ca7ca7={tag='Block',UI=screen.env.UI,getGUID=function() return 'ca7ca7' end}
local r=f:runtime()
r.dispatch('Blue',{type='post',kind='closed',give={immediate={},future={wood=2}},receive={immediate={},future={brick=1}}})
print(screen.xml)
"""
        result = subprocess.run([str(LUA), '-'], input=script, text=True, cwd=ROOT, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        root = ET.fromstring(result.stdout)
        self.assertNotIn('visibility', root.attrib)
        self.assertEqual(root.get('scale'), '2.6 2.6 1')
        self.assertEqual(root.get('position'), '0 0 -110')
        self.assertEqual(root.get('rotation'), '0 0 180')
        advanced = root.find(".//*[@id='capcat_public_advanced']")
        self.assertEqual(advanced.get('active'), 'true')
        layout = next(iter(advanced))
        required = sum(float(child.get('preferredHeight')) for child in layout)
        required += (len(layout) - 1) * float(layout.get('spacing'))
        available = float(root.get('height')) - sum(map(float, root.get('padding').split()[2:]))
        self.assertLessEqual(required, available)
        self.assertFalse(root.findall('.//Dropdown'))
        for e in root.iter():
            self.assertNotIn('onValueChanged', e.attrib)
            if 'onClick' in e.attrib:
                self.assertEqual(e.get('onClick'), 'Global/capcatScreenClick')
                self.assertRegex(e.get('id'), r'^capcat_public_book_(sells|buys|closed)_(prev|next)$')
        closed = root.find(".//*[@id='capcat_public_book_closed_row_1']")
        self.assertIn('2 wood Future', closed.get('tooltip'))
        self.assertIn('1 brick Future', closed.get('tooltip'))
        ids = [e.get('id') for e in root.iter() if e.get('id')]
        self.assertEqual(len(ids), len(set(ids)))

    def test_window_has_only_one_opaque_background_to_avoid_diagonal_rendering_seams(self):
        for case in self.cases:
            window = case.find(".//*[@id='capcat_Red_window']")
            self.assertEqual(window.get('color'), '#00000000')
            self.assertEqual(next(iter(window)).get('color'), '#F3E8CF')

    def test_scroll_content_is_top_aligned_and_bars_hide_until_needed(self):
        for suffix in ('normal', 'edit_give_scroll', 'edit_receive_scroll'):
            scroll = self.element('editor', 'capcat_Red_' + suffix)
            self.assertEqual(scroll.get('verticalScrollbarVisibility'), 'AutoHide')
            self.assertNotEqual(scroll.get('noScrollbars'), 'true')
        content = self.element('editor', 'capcat_Red_edit_give_content')
        scroll = self.element('editor', 'capcat_Red_edit_give_scroll')
        self.assertEqual(content.get('rectAlignment'), 'UpperLeft')
        self.assertEqual(content.get('offsetXY'), '0 0')
        self.assertEqual(content.get('padding'), '0 0 2 2')
        self.assertGreater(float(content.get('height')), float(scroll.get('preferredHeight')))

    def test_caption_overflow_and_chart_hit_regions_use_native_supported_attributes(self):
        for case, element_id in [('editor', 'capcat_Red_edit_give_slot_1_resource'), ('advanced', 'capcat_Red_market_resource')]:
            dropdown = self.element(case, element_id)
            self.assertEqual(dropdown.get('verticalOverflow'), 'Overflow')
            self.assertEqual(dropdown.get('textAlignment'), 'MiddleLeft')
            self.assertEqual(dropdown.get('height'), '26')
        point = self.element('advanced', 'capcat_Red_chart_point_1')
        self.assertEqual(point.tag, 'Button')
        self.assertEqual(point.get('width'), '28')
        self.assertEqual(point.get('height'), '28')
        self.assertIsNotNone(point.get('onClick'))

    def active_normal_rows(self, case):
        content = self.element(case, 'capcat_Red_normal_content')
        return [row for row in content if row.get('active') == 'true']

    def test_market_has_only_one_view_with_all_resource_selection(self):
        dropdown = self.element('market', 'capcat_Red_market_resource')
        self.assertEqual([e.text for e in dropdown], ['All resources', 'Wood', 'Brick', 'Sheep', 'Wheat', 'Ore'])
        self.assertEqual(dropdown.get('value'), '0')
        self.assertEqual(self.element('market', 'capcat_Red_advanced').get('active'), 'true')
        for suffix in ('modes', 'simple', 'advanced_mode', 'market_filters'):
            self.assertIsNone(self.element('market', 'capcat_Red_' + suffix))

    def test_market_keeps_open_book_sides_and_a_separate_closed_trade_section(self):
        book = self.element('advanced', 'capcat_Red_book')
        groups = list(book) + [self.element('advanced', 'capcat_Red_book_closed')]
        self.assertEqual([next(iter(group)).get('id') for group in groups],
                         ['capcat_Red_book_sells_label', 'capcat_Red_book_buys_label', 'capcat_Red_book_closed_label'])
        for group in groups:
            self.assertLessEqual(sum(float(e.get('preferredHeight')) for e in group) +
                                 (len(group)-1) * float(group.get('spacing')), float(group.get('preferredHeight')))
        panel = self.element('advanced', 'capcat_Red_advanced')
        layout = next(iter(panel))
        self.assertLessEqual(sum(float(e.get('preferredHeight')) for e in layout) +
                             (len(layout)-1) * float(layout.get('spacing')), float(panel.get('preferredHeight')))
        for side in ('give', 'receive'):
            basket = self.element('advanced', 'capcat_Red_book_closed_row_1_' + side)
            self.assertEqual(len([e for e in basket if e.tag == 'HorizontalLayout']), 5)
            self.assertLessEqual(5*46, float(basket.get('preferredWidth')))

    def test_filtered_market_hides_closed_section_and_fits_barter_rows(self):
        self.assertEqual(self.element('filtered', 'capcat_Red_book_closed').get('active'), 'false')
        self.assertEqual(self.element('advanced', 'capcat_Red_book_closed').get('active'), 'true')
        self.assertEqual(self.element('filtered', 'capcat_Red_advanced').get('preferredHeight'), '400')
        self.assertEqual(self.element('filtered', 'capcat_Red_window').get('height'), '520')
        for side in ('sells', 'buys'):
            row = self.element('filtered', f'capcat_Red_book_{side}_row_1')
            layout = next(iter(row))
            required = sum(float(e.get('preferredWidth')) for e in layout)
            required += sum(map(float, layout.get('padding').split()[:2]))
            required += (len(layout)-1)*float(layout.get('spacing'))
            self.assertLessEqual(required, float(row.get('preferredWidth')))
        terms = self.element('filtered', 'capcat_Red_book_sells_row_1_when')
        self.assertEqual(terms.get('text'), 'Future · ≈0.25 gold')
        self.assertIn('1 brick Future', self.element('filtered', 'capcat_Red_book_sells_row_1').get('tooltip'))

    def test_chart_markers_use_resource_drawings_and_lines_preserve_identity(self):
        for index, resource in ((1, 'wood'), (2, 'ore'), (3, 'wood'), (4, 'ore')):
            marker = self.element('advanced', f'capcat_Red_chart_point_{index}')
            self.assertEqual(marker.get('text'), '')
            icon = self.element('advanced', f'capcat_Red_chart_point_{index}_icon_{resource}')
            self.assertEqual(icon.get('active'), 'true')
            self.assertTrue(all(e.get('raycastTarget') == 'false' for e in icon))
        line = self.element('advanced', 'capcat_Red_chart_line_3')
        self.assertEqual(line.get('active'), 'true')
        self.assertEqual(line.get('color'), '#38633D77')
        self.assertIsNotNone(self.element('advanced', 'capcat_Red_resource_key'))

    def test_ledger_and_activity_cards_fit_shared_columns_and_scroll_content(self):
        for case in ('ledger', 'activity'):
            rows = self.active_normal_rows(case)
            self.assertTrue(rows)
            content = self.element(case, 'capcat_Red_normal_content')
            height = sum(float(row.get('preferredHeight')) for row in rows)
            height += len(rows) * float(content.get('spacing')) + 4
            self.assertGreaterEqual(float(content.get('height')), height)
            for row in rows:
                layout = next(iter(row))
                active = [e for e in layout if e.get('active') == 'true']
                padding = layout.get('padding').split()
                width = sum(float(e.get('preferredWidth')) for e in active)
                width += max(0, len(active) - 1) * float(layout.get('spacing'))
                width += float(padding[0]) + float(padding[1])
                self.assertLessEqual(width, 610, f'{case}: {row.get("id")}')
                self.assertTrue(all(float(e.get('preferredHeight')) <= float(row.get('preferredHeight')) for e in active))
        ledger_rows = self.active_normal_rows('ledger')
        statuses = [e for row in ledger_rows for e in next(iter(row))
                    if e.get('active') == 'true' and 'Pending' in e.get('text', '')]
        self.assertEqual(len(statuses), 5)
        debt_cells = [e for row in ledger_rows for e in next(iter(row))
                      if e.get('active') == 'true' and '→' in e.get('text', '')]
        self.assertEqual(len(debt_cells), 10)
        self.assertTrue(all('→' in e.get('tooltip', '') for e in debt_cells))
        self.assertGreater(float(self.element('ledger', 'capcat_Red_normal_content').get('height')), 430)
        self.assertEqual(self.element('ledger', 'capcat_Red_normal').get('verticalScrollbarVisibility'), 'AutoHide')

    def test_exchange_has_implied_prices_without_gold_controls(self):
        nav = self.element('market', 'capcat_Red_tabs')
        self.assertEqual([tab.get('id') for tab in nav],
                         ['capcat_Red_tab_' + tab for tab in ('market', 'activity', 'ledger', 'compose')])
        self.assertIn('Implied gold per card', self.element('advanced', 'capcat_Red_chart_heading').get('text'))
        for case in self.cases:
            for node in case.iter():
                element_id = node.get('id', '')
                self.assertNotIn('_gold', element_id)
                self.assertFalse(element_id.endswith('_balance'))


if __name__ == '__main__':
    unittest.main()
