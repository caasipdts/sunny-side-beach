{
    "name": "Wold Lights Asset Integration",
    "version": "19.0.1.0.0",
    "author": "Wold Lights",
    "category": "Maintenance/Management",
    "summary": "Link equipment to inventory serials and purchase traceability.",
    "license": "LGPL-3",
    "depends": ["maintenance", "purchase_stock"],
    "data": [
        "data/ir_sequence_data.xml",
        "views/maintenance_equipment_views.xml",
    ],
    "post_init_hook": "post_init_hook",
    "installable": True,
    "application": False,
}
