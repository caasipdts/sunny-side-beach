from . import models


def post_init_hook(env):
    equipment_model = env['maintenance.equipment'].sudo()
    lots_by_name = {}
    equipment_without_lot = equipment_model.search([
        ('lot_id', '=', False),
        ('serial_no', '!=', False),
    ])
    lot_names = equipment_without_lot.mapped('serial_no')

    if lot_names:
        lots = env['stock.lot'].sudo().search([('name', 'in', lot_names)])
        for lot in lots:
            lots_by_name.setdefault(lot.name, []).append(lot)

    assigned_lot_ids = set(equipment_model.search([
        ('active', '=', True),
        ('lot_id', '!=', False),
    ]).mapped('lot_id').ids)

    for equipment in equipment_model.search([]):
        vals = {}
        if not equipment.lot_id and equipment.serial_no:
            candidates = lots_by_name.get(equipment.serial_no, [])
            if len(candidates) == 1:
                lot = candidates[0]
                company_matches = not lot.company_id or lot.company_id == equipment.company_id
                product_matches = not equipment.product_id or equipment.product_id == lot.product_id
                already_assigned = equipment.active and lot.id in assigned_lot_ids
                if company_matches and product_matches and not already_assigned:
                    vals.update({
                        'lot_id': lot.id,
                        'product_id': lot.product_id.id,
                    })
                    if equipment.active:
                        assigned_lot_ids.add(lot.id)

        if not equipment.asset_reference:
            vals['asset_reference'] = env['ir.sequence'].next_by_code(
                'wold_lights_asset_integration.asset'
            )
        if vals:
            equipment.write(vals)