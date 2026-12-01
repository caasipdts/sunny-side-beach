Wold Lights Asset Integration
=============================

This Odoo 19.0 Community addon links Maintenance equipment to stock products,
inventory lots/serials, and the purchase lines recorded on completed supplier
receipts. Purchase information is derived from stock movements and is
read-only; selecting a lot without a matching purchase receipt does not invent
a purchase or supplier.

Products and inventory lots are optional. This supports third-party equipment
and equipment whose products are not lot-tracked. Use the Sourcing Note to
document such sourcing. A lot must belong to the selected product, and the
same lot cannot be assigned to more than one active equipment record. Archive
replaced equipment rather than deleting it; its asset reference and history
are retained.

Existing equipment
------------------

On installation, the addon preserves existing equipment records and assigns
asset references where they are missing. It links an existing record to a lot
only when its existing Serial Number exactly matches one unique inventory lot
name, the product/company are compatible, and the lot is not assigned to
another active equipment record. Ambiguous or unmatched records are left
unchanged and can be linked manually from Inventory & Purchase. This makes the
three existing test records eligible for linking without recreating them,
provided their serial values uniquely match the corresponding stock lots.

Replacement workflow
--------------------

Archive the old equipment record, then create a new record for the replacement
unit and assign its inventory lot. The archived record remains available for
maintenance and installation history.
