"""정책이 위반을 실제로 잡는지 확인하는 단위 시험(가짜 plan JSON).
실행: python3 -m unittest policies/test_check_plan.py -v  (terraform 폴더에서)"""
import copy, os, sys, unittest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_plan as cp

L = cp.load_limits([])

def rc(addr, typ, after, actions=('no-op',)):
    return {'address': addr, 'mode': 'managed', 'type': typ, 'change': {'actions': list(actions), 'after': after, 'before': after}}

def vm(name, off='Small', expunge=True):
    return rc(f'module.x["{name}"].cloudstack_instance.this', 'cloudstack_instance',
              {'name': f'{name}-<학번>', 'service_offering': off, 'expunge': expunge})

GOOD = {'resource_changes': [
    rc('cloudstack_vpc.main', 'cloudstack_vpc', {'vpc_offering': 'Redundant VPC offering'}),
    rc('cloudstack_network_acl_rule.tier["web"]', 'cloudstack_network_acl_rule', {'rule': [
        {'traffic_type': 'ingress', 'cidr_list': ['10.0.0.10/32', '192.168.0.0/16'], 'ports': ['80'], 'protocol': 'tcp'},
        {'traffic_type': 'egress', 'cidr_list': ['0.0.0.0/0'], 'ports': ['123'], 'protocol': 'udp'},
        {'traffic_type': 'egress', 'cidr_list': ['10.0.10.55/32'], 'ports': ['80'], 'protocol': 'tcp'}]}),
    vm('web-1'), vm('web-2'), vm('db-1', 'Medium'), vm('db-2', 'Medium'),
    rc('cloudstack_network_acl.tier["web"]', 'cloudstack_network_acl', {}),
    rc('cloudstack_network_acl_rule.egress_deny["web"]', 'cloudstack_network_acl_rule', {'rule': [
        {'traffic_type': 'egress', 'action': 'deny', 'cidr_list': ['0.0.0.0/0'], 'protocol': 'all'}]}),
    rc('cloudstack_ipaddress.lb', 'cloudstack_ipaddress', {'ip_address': '10.0.0.200'}),
    rc('cloudstack_ipaddress.ssh', 'cloudstack_ipaddress', {'ip_address': '10.0.0.201'}),
    rc('cloudstack_network_acl_rule.tier["ops"]', 'cloudstack_network_acl_rule', {'rule': [
        {'traffic_type': 'egress', 'cidr_list': ['10.0.0.200/32'], 'ports': ['80'], 'protocol': 'tcp'}]})]}

def add_egress(p, cidr, proto='tcp', ports=('443',), tier='web'):
    r = {'traffic_type': 'egress', 'ports': list(ports), 'protocol': proto}
    if cidr is not None:
        r['cidr_list'] = [cidr]
    rule = next(x for x in p['resource_changes'] if x['address'] == f'cloudstack_network_acl_rule.tier["{tier}"]')
    rule['change']['after']['rule'].append(r)
    return p

def status(plan, prefix):
    return [s for n, s, _ in cp.check(plan, L) if n.startswith(prefix)][0]

class PolicyTest(unittest.TestCase):
    def test_good_plan_passes(self):
        self.assertTrue(all(s != 'FAIL' for _, s, _ in cp.check(GOOD, L)))

    def test_open_ingress_fails(self):
        p = copy.deepcopy(GOOD); p['resource_changes'][1]['change']['after']['rule'][0]['cidr_list'] = ['0.0.0.0/0']
        self.assertEqual(status(p, 'P1'), 'FAIL')

    def test_external_non_32_fails(self):
        p = copy.deepcopy(GOOD); p['resource_changes'][1]['change']['after']['rule'][0]['cidr_list'] = ['10.0.0.0/24']
        self.assertEqual(status(p, 'P1'), 'FAIL')

    def test_egress_any_https_fails(self):
        p = copy.deepcopy(GOOD); p['resource_changes'][1]['change']['after']['rule'][1].update(protocol='tcp', ports=['443'])
        self.assertEqual(status(p, 'P2'), 'FAIL')

    def test_missing_expunge_fails(self):
        p = copy.deepcopy(GOOD); p['resource_changes'].append(vm('cache-1', expunge=None))
        self.assertEqual(status(p, 'P3'), 'FAIL')

    def test_over_budget_fails(self):
        p = copy.deepcopy(GOOD); p['resource_changes'] += [vm(f'big-{i}', 'XLarge') for i in range(2)]
        self.assertEqual(status(p, 'P4'), 'FAIL')

    def test_non_redundant_vpc_fails(self):
        p = copy.deepcopy(GOOD); p['resource_changes'][0]['change']['after']['vpc_offering'] = 'Default VPC offering'
        self.assertEqual(status(p, 'P5'), 'FAIL')

    def test_single_web_fails(self):
        p = copy.deepcopy(GOOD); del p['resource_changes'][3]
        self.assertEqual(status(p, 'P6'), 'FAIL')

    def test_db_replace_fails_without_allow(self):
        p = copy.deepcopy(GOOD); p['resource_changes'][4]['change']['actions'] = ['delete', 'create']
        os.environ.pop('ALLOW_DESTROY', None)
        self.assertEqual(status(p, 'P7 '), 'FAIL')
        os.environ['ALLOW_DESTROY'] = '1'
        try:
            self.assertEqual(status(p, 'P7 '), 'PASS')
        finally:
            os.environ.pop('ALLOW_DESTROY')

    def test_missing_egress_deny_fails(self):
        p = copy.deepcopy(GOOD); p['resource_changes'] = [r for r in p['resource_changes'] if 'egress_deny' not in r['address']]
        self.assertEqual(status(p, 'P8'), 'FAIL')

    # 12/02 보강분(Gemini 독립 검토 지적): 우회 · 오탐 사례
    def test_ingress_deny_any_passes(self):
        p = copy.deepcopy(GOOD); p['resource_changes'][1]['change']['after']['rule'].append(
            {'traffic_type': 'ingress', 'action': 'deny', 'cidr_list': ['0.0.0.0/0'], 'protocol': 'all'})
        self.assertEqual(status(p, 'P1'), 'PASS')

    def test_egress_split_any_fails(self):
        self.assertEqual(status(add_egress(copy.deepcopy(GOOD), '0.0.0.0/1'), 'P2'), 'FAIL')

    def test_egress_public_host_fails(self):
        self.assertEqual(status(add_egress(copy.deepcopy(GOOD), '1.1.1.1/32'), 'P2'), 'FAIL')

    def test_egress_lb_host_passes(self):
        self.assertEqual(status(add_egress(copy.deepcopy(GOOD), '10.0.0.200/32', ports=('80',), tier='ops'), 'P2'), 'PASS')

    def test_egress_lb_host_other_port_fails(self):
        self.assertEqual(status(add_egress(copy.deepcopy(GOOD), '10.0.0.200/32', ports=('22',), tier='ops'), 'P2'), 'FAIL')

    # 12/02 2차 보강분(2차 독립 검토 지적)
    def test_egress_lb_from_web_fails(self):
        self.assertEqual(status(add_egress(copy.deepcopy(GOOD), '10.0.0.200/32', ports=('80',), tier='web'), 'P2'), 'FAIL')

    def test_egress_ssh_ip_fails(self):
        self.assertEqual(status(add_egress(copy.deepcopy(GOOD), '10.0.0.201/32', ports=('80',), tier='ops'), 'P2'), 'FAIL')

    def test_ingress_unknown_source_warns(self):
        p = copy.deepcopy(GOOD); p['resource_changes'][1]['change']['after']['rule'].append(
            {'traffic_type': 'ingress', 'ports': ['22'], 'protocol': 'tcp'})
        self.assertEqual(status(p, 'P1'), 'WARN')

    def test_egress_unknown_target_warns(self):
        self.assertEqual(status(add_egress(copy.deepcopy(GOOD), None, ports=('80',)), 'P2'), 'WARN')

    def test_db_rename_replace_fails(self):
        p = copy.deepcopy(GOOD); ch = p['resource_changes'][4]['change']
        ch['actions'] = ['delete', 'create']; ch['after'] = dict(ch['before'], name='renamed-1')
        os.environ.pop('ALLOW_DESTROY', None)
        self.assertEqual(status(p, 'P7 '), 'FAIL')

if __name__ == '__main__':
    unittest.main()
