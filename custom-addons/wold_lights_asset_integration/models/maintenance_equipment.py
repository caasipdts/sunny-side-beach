from dateutil.relativedelta import relativedelta

from odoo import _, api, fields, models
from odoo.exceptions import UserError, ValidationError


class MaintenanceEquipment(models.Model):
    _inherit = 'maintenance.equipment'

    product_id = fields.Many2one(
        'product.product',
        string='Product',
        check_company=True,
        domain="[('is_storable', '=', True)]",
    )
    lot_id = fields.Many2one(
        'stock.lot',
        string='Inventory Serial Number',
        ondelete='restrict',
        check_company=True,
        domain="[('product_id', '=', product_id)]",
        copy=False,
    )
    purchase_line_id = fields.Many2one(
        'purchase.order.line',
        string='Purchase Order Line',
        compute='_compute_purchase_traceability',
        readonly=True,
    )
    purchase_order_id = fields.Many2one(
        'purchase.order',
        string='Purchase Order',
        compute='_compute_purchase_traceability',
        readonly=True,
    )
    supplier_id = fields.Many2one(
        'res.partner',
        string='Supplier',
        compute='_compute_purchase_traceability',
        readonly=True,
    )
    purchase_currency_id = fields.Many2one(
        'res.currency',
        compute='_compute_purchase_traceability',
        readonly=True,
    )
    purchase_cost = fields.Monetary(
        string='Purchase Cost',
        compute='_compute_purchase_traceability',
        currency_field='purchase_currency_id',
        readonly=True,
    )
    receipt_date = fields.Date(
        string='Receipt Date',
        compute='_compute_purchase_traceability',
        readonly=True,
    )
    asset_reference = fields.Char(
        string='Asset Reference',
        copy=False,
        default=lambda self: self.env['ir.sequence'].next_by_code(
            'wold_lights_asset_integration.asset'
        ),
    )
    installation_reference = fields.Char(string='Installation Reference', copy=False)
    customer_id = fields.Many2one('res.partner', string='Customer', check_company=True)
    installation_location = fields.Char(string='Installation Location')
    installation_date = fields.Date(string='Installation Date')
    commissioning_date = fields.Date(string='Commissioning Date')
    installed_by_id = fields.Many2one('res.partner', string='Installed By', check_company=True)
    sourcing_note = fields.Text(
        string='Sourcing Note',
        help='Record third-party or other sourcing when there is no linked company purchase.',
    )
    warranty_provider_id = fields.Many2one(
        'res.partner',
        string='Warranty Provider',
        check_company=True,
    )
    warranty_type = fields.Selection(
        [
            ('manufacturer', 'Manufacturer'),
            ('supplier', 'Supplier'),
            ('extended', 'Extended'),
            ('other', 'Other'),
        ],
        string='Warranty Type',
    )
    warranty_start_date = fields.Date(string='Warranty Start Date')
    warranty_duration_months = fields.Integer(string='Warranty Duration (Months)')
    warranty_expiry_date = fields.Date(
        string='Warranty Expiry Date',
        compute='_compute_warranty_expiry_date',
    )
    warranty_status = fields.Selection(
        [
            ('none', 'Not Set'),
            ('upcoming', 'Upcoming'),
            ('active', 'Active'),
            ('expired', 'Expired'),
        ],
        string='Warranty Status',
        compute='_compute_warranty_status',
    )
    warranty_document = fields.Binary(string='Warranty Document', attachment=True)
    warranty_document_filename = fields.Char(string='Warranty Document Filename')

    _asset_reference_unique = models.Constraint(
        'unique(asset_reference)',
        'The Wold Lights asset reference must be unique.',
    )
    _active_lot_unique = models.UniqueIndex(
        '(lot_id) WHERE lot_id IS NOT NULL AND active IS TRUE',
        'This inventory serial number is already assigned to active equipment.',
    )

    @api.depends('lot_id')
    def _compute_purchase_traceability(self):
        for equipment in self:
            equipment.purchase_line_id = False
            equipment.purchase_order_id = False
            equipment.supplier_id = False
            equipment.purchase_currency_id = False
            equipment.purchase_cost = 0.0
            equipment.receipt_date = False

        lot_ids = self.mapped('lot_id').ids
        if not lot_ids:
            return

        receipt_lines = self.env['stock.move.line'].search(
            [
                ('lot_id', 'in', lot_ids),
                ('product_id', 'in', self.mapped('lot_id.product_id').ids),
                ('state', '=', 'done'),
                ('location_id.usage', '=', 'supplier'),
                ('location_dest_id.usage', '=', 'internal'),
                ('move_id.purchase_line_id', '!=', False),
                ('picking_id.date_done', '!=', False),
            ],
        )
        first_receipt_by_lot = {}
        for line in sorted(
            receipt_lines,
            key=lambda item: (item.picking_id.date_done, item.id),
        ):
            first_receipt_by_lot.setdefault(line.lot_id.id, line)

        for equipment in self:
            line = first_receipt_by_lot.get(equipment.lot_id.id)
            if line:
                purchase_line = line.move_id.purchase_line_id
                purchase_order = purchase_line.order_id
                equipment.purchase_line_id = purchase_line
                equipment.purchase_order_id = purchase_order
                equipment.supplier_id = purchase_order.partner_id
                equipment.purchase_currency_id = purchase_order.currency_id
                equipment.purchase_cost = purchase_line.price_unit
                equipment.receipt_date = fields.Date.to_date(line.picking_id.date_done)

    @api.depends('warranty_start_date', 'warranty_duration_months', 'warranty_date')
    def _compute_warranty_expiry_date(self):
        for equipment in self:
            if equipment.warranty_start_date and equipment.warranty_duration_months:
                equipment.warranty_expiry_date = (
                    equipment.warranty_start_date
                    + relativedelta(months=equipment.warranty_duration_months)
                    - relativedelta(days=1)
                )
            else:
                equipment.warranty_expiry_date = equipment.warranty_date

    @api.depends('warranty_start_date', 'warranty_expiry_date')
    def _compute_warranty_status(self):
        today = fields.Date.context_today(self)
        for equipment in self:
            if not equipment.warranty_expiry_date:
                equipment.warranty_status = 'none'
            elif equipment.warranty_start_date and equipment.warranty_start_date > today:
                equipment.warranty_status = 'upcoming'
            elif equipment.warranty_expiry_date >= today:
                equipment.warranty_status = 'active'
            else:
                equipment.warranty_status = 'expired'

    @api.onchange('lot_id')
    def _onchange_lot_id(self):
        if self.lot_id:
            self.product_id = self.lot_id.product_id

    @api.onchange('product_id')
    def _onchange_product_id(self):
        if self.lot_id and self.lot_id.product_id != self.product_id:
            self.lot_id = False

    @api.model_create_multi
    def create(self, vals_list):
        for vals in vals_list:
            if vals.get('lot_id') and not vals.get('product_id'):
                lot = self.env['stock.lot'].browse(vals['lot_id'])
                vals['product_id'] = lot.product_id.id
        return super().create(vals_list)

    def write(self, vals):
        if vals.get('lot_id') and 'product_id' not in vals:
            lot = self.env['stock.lot'].browse(vals['lot_id'])
            vals = {**vals, 'product_id': lot.product_id.id}
        return super().write(vals)

    @api.constrains('product_id', 'lot_id')
    def _check_product_matches_lot(self):
        for equipment in self:
            if equipment.lot_id and equipment.product_id != equipment.lot_id.product_id:
                raise ValidationError(
                    _('The selected inventory serial number must belong to the selected product.')
                )

    @api.constrains('active', 'lot_id')
    def _check_active_lot_assignment(self):
        for equipment in self.filtered(lambda item: item.active and item.lot_id):
            duplicate = self.search_count([
                ('id', '!=', equipment.id),
                ('lot_id', '=', equipment.lot_id.id),
                ('active', '=', True),
            ])
            if duplicate:
                raise ValidationError(
                    _('This inventory serial number is already assigned to active equipment.')
                )

    @api.constrains('warranty_duration_months')
    def _check_warranty_duration(self):
        if any(equipment.warranty_duration_months < 0 for equipment in self):
            raise ValidationError(_('Warranty duration cannot be negative.'))

    @api.ondelete(at_uninstall=False)
    def _unlink_equipment_with_asset_history(self):
        if self.filtered('asset_reference'):
            raise UserError(
                _(
                    'Equipment with an asset reference cannot be deleted. Archive it instead '
                    'so its replacement and maintenance history remain available.'
                )
            )
