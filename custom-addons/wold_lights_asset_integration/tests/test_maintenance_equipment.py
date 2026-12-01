import psycopg2

from odoo.exceptions import ValidationError
from odoo.tests import TransactionCase, tagged


@tagged('post_install', '-at_install')
class TestMaintenanceEquipmentAssetIntegration(TransactionCase):

    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.product = cls.env['product.product'].create({
            'name': 'Hybrid inverter for asset test',
            'is_storable': True,
            'tracking': 'serial',
        })
        cls.other_product = cls.env['product.product'].create({
            'name': 'Other inverter for asset test',
            'is_storable': True,
            'tracking': 'serial',
        })
        cls.lot = cls.env['stock.lot'].create({
            'name': 'WOLD-TEST-001',
            'product_id': cls.product.id,
        })

    def test_inventory_serial_sets_product(self):
        equipment = self.env['maintenance.equipment'].create({
            'name': 'Hybrid inverter',
            'lot_id': self.lot.id,
        })

        self.assertEqual(equipment.product_id, self.product)

    def test_inventory_serial_must_match_product(self):
        with self.assertRaises(ValidationError):
            self.env['maintenance.equipment'].create({
                'name': 'Mismatched inverter',
                'product_id': self.other_product.id,
                'lot_id': self.lot.id,
            })

    def test_serial_can_be_reassigned_after_archiving(self):
        equipment_model = self.env['maintenance.equipment']
        original = equipment_model.create({
            'name': 'Original inverter',
            'lot_id': self.lot.id,
        })

        with self.assertRaises((ValidationError, psycopg2.IntegrityError)):
            with self.cr.savepoint():
                equipment_model.create({
                    'name': 'Duplicate inverter',
                    'lot_id': self.lot.id,
                })

        original.active = False
        replacement = equipment_model.create({
            'name': 'Replacement inverter',
            'lot_id': self.lot.id,
        })
        self.assertTrue(replacement.active)
        self.assertTrue(original.exists())
