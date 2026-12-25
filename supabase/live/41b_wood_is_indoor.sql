-- File 41b: wooden pieces are indoor products (GM, 25 Dec 2026), except woodlog pieces (Kino, Jumanji, Congo...), which belong to Timbera.
-- Moves the wooden pieces whose collection was a guess (not taken from the catalogue) into Indoor Living / Indoor Swings,
-- and places three wooden tables that had no category (Arco Table, Table 2 ID, Ezra Table). Each product moves only if it is
-- still in the collection it had after file 41a, so changes made by hand since then are kept. One statement, safe to run again.
with v(id, name, brand, cat, coll, code, was) as (values
  ('0f7adaed-bc7a-5e8c-9587-9486186d74b7'::uuid, 'Arco Table', 'MS', 'Dining table', 'INDOOR', 'MS-ARCO-DT', null),
  ('1267a0b2-fa3e-5559-925b-172415ade8e0'::uuid, 'Avatar Sofa - Two Seater', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('575b2c19-2378-5b09-88ce-53d7b215ba53'::uuid, 'Avatar Sofa (Single Seater)', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('a2030ffc-8bdd-5381-b26c-5ea51864ea5a'::uuid, 'Jerry - Stool', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('ed4b210a-99fb-5a47-a279-4502296674ac'::uuid, 'Perle Three Seater', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('5254d2fa-33b6-51e9-8567-4694d6ef6d03'::uuid, 'Eadris- Wooden Handrest - Two seater', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('db3dcac4-8518-5fe5-8db4-0c5ac53efc3b'::uuid, 'Kumo Swing', 'UJ', null, 'INDOOR', null, 'OUTDOOR'),
  ('b432099d-3f60-5ea4-8ac9-1f72c51eff20'::uuid, 'Milano - Two Seater Swing (RB) Melamine Polish', 'UJ', null, 'INDOOR', null, 'OUTDOOR'),
  ('3e7bacfa-9112-515c-bb27-f3978d896633'::uuid, 'Ruyi Bar Table', 'MS', null, 'INDOOR', null, 'AFTERHR'),
  ('6a79e144-8b3c-5f10-8ffe-8e54d8072d87'::uuid, 'Ruyi Console', 'MS', null, 'INDOOR', null, 'ARDENZA'),
  ('12c9684b-b700-5de2-9c30-d646c8285230'::uuid, 'Saisei Bench', 'MS', null, 'TIMBERA', null, 'INDOOR'),
  ('0b7ce5de-464e-5659-9a38-e260de4b50b2'::uuid, 'Tom - Stool', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('87a6f427-5683-584c-be8e-28bc9ef61e33'::uuid, 'Matrix-Single Seater', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('ea175619-259e-5781-9603-0855b674f66f'::uuid, 'Madrid - L shape', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('81834c46-a415-5492-847e-9ccb065c2140'::uuid, 'Zyra Center Table', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('c170cd8b-3b56-544c-b514-fdaaa2fedede'::uuid, 'Rocking Chair', 'MS', null, 'INDOOR', null, 'HAVEN'),
  ('d22050f8-d518-5e90-ae15-b110cd166ea3'::uuid, 'Neo Cafe Chair', 'MS', null, 'INDOOR', null, 'AUREN'),
  ('029c2ae2-c1a1-5f0c-aeef-cbc62056f559'::uuid, 'Sora Dining Table - 4 seater', 'MS', null, 'INDOOR', null, 'ALFRESCO'),
  ('3bba39a7-1bc8-5e05-8577-152408d00c03'::uuid, 'Koki Bar Stool', 'MS', null, 'INDOOR', null, 'AFTERHR'),
  ('b3a473aa-c41f-5e66-92ae-e525c3d23eed'::uuid, 'Eadris Pouffee', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('a6ac78e9-c079-5d8e-8d49-dcdbdaa196b7'::uuid, 'Eadris Center Table', 'MS', null, 'TIMBERA', null, 'LOOMA'),
  ('8fe0a8b2-9ca9-595c-a30c-5a138da2ca74'::uuid, 'Eadris Single Seater', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('d3ca3adf-4d36-5317-921f-05b0ad181bf4'::uuid, 'Eadris- Cushion Handrest - Two seater', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('4974d8ef-599c-52d9-a6c1-6fab5ee6a5dd'::uuid, 'Kori Dining Chair', 'MS', null, 'INDOOR', null, 'ALFRESCO'),
  ('d9291692-f8be-5e94-ad8a-37980dd07b46'::uuid, 'Kori Dining Table', 'MS', null, 'INDOOR', null, 'ALFRESCO'),
  ('bf8ce33f-6832-5bd6-8635-431074c3a491'::uuid, 'Fero - Dining Chair', 'MS', null, 'INDOOR', null, 'ALFRESCO'),
  ('a656e3a2-6fc5-5e72-a213-0c8e1df713bf'::uuid, 'Perle Centre Table', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('45251fd1-8f55-58d1-9db6-256220f2a01e'::uuid, 'Zyra Single Seater Sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('3e4b2e54-7751-544d-ba13-a2dfa86dbaf9'::uuid, 'Zyra Two Seater Sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('d152a68b-fbea-5029-a268-208c9bf72d27'::uuid, 'Eadris Three Seater', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('2d8239a5-146b-5139-8f9c-cf6a267e8921'::uuid, 'Eadris - Two Seater Sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('54c905d8-eb58-506d-b236-c84bef0c97fc'::uuid, 'Perle L Shaped sofa set', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('187b0702-38fe-5874-a662-832074a04407'::uuid, 'Cere Coffee Chair', 'MS', null, 'INDOOR', null, 'AUREN'),
  ('e5564022-214a-5adf-be8c-c50cad5ccbfd'::uuid, 'Perle Two Seater Sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('be23ab74-1b19-5dea-989c-4e78ead1348f'::uuid, 'Rika L- sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('bdd9a9b0-96ff-5af6-a4a0-2a591df1011c'::uuid, 'Rika Two Seater sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('55616a1a-fef7-5188-acd8-e0a89fdd8b2a'::uuid, 'Eadris Single Cushion Seater', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('164ddf5c-c9dd-57be-b02b-4f22642513c4'::uuid, 'Nexa Center Table', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('899acd5c-e755-5628-9c77-e91341251b2c'::uuid, 'Nexa Single Seater Sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('ffd47ca6-a723-5170-8019-6636f5849df0'::uuid, 'Diwano Three Seater Sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('18cbd39b-5f81-5835-af5d-64ba6d80c2a0'::uuid, 'Diwano Two Seater Sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('8c85e284-2872-5fa1-846c-bf17158f8c87'::uuid, 'Liva Coffee chair', 'MS', null, 'INDOOR', null, 'AUREN'),
  ('c54ee675-e671-53f1-8fd7-dfb511d472df'::uuid, 'Vista Console', 'MS', null, 'INDOOR', null, 'ARDENZA'),
  ('eeff1643-c672-52f8-9ea0-02feeb457c04'::uuid, 'Arbor Center Table', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('43e0698e-3cc6-594d-b79f-0701484df09a'::uuid, 'Arbor Single Seater Sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('6534380a-ac37-5dd3-be17-208eb10fb130'::uuid, 'Arbor Three Seater Sofa', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('2466a5a7-f44f-5c56-a207-cef47ca84913'::uuid, 'Mijo Dining Chair', 'MS', null, 'INDOOR', null, 'ALFRESCO'),
  ('5fa6cad7-f7a9-5dc5-a956-43e4f4e2113c'::uuid, 'Neo Bench', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('1554cded-f566-5121-9623-fdcd1ba465eb'::uuid, 'Ezra chair', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('7bfa1e8b-d1aa-5a12-9ceb-0d9e46199f43'::uuid, 'Navor Center Table', 'MS', null, 'INDOOR', null, 'LOOMA'),
  ('d5543b48-2e89-52ee-b463-c1b8b4f94c6d'::uuid, 'Table 2 -ID', 'MS', 'Dining table', 'INDOOR', 'MS-TABLE2-DT-ID', null),
  ('3ddd86a6-2cc8-5551-95dc-ea3508608002'::uuid, 'Ezra Table', 'MS', 'Side table', 'INDOOR', 'MS-EZRA-ST', null)
), x as (
  select v.*, b.id as brand_id,
    (select c.id from public.product_categories c where lower(c.name) = lower(v.cat) and c.parent_id is null and c.is_active order by c.created_at limit 1) as cat_id
  from v join public.brands b on b.code = v.brand
), upd as (
  update public.products p set
    brand_id = coalesce(p.brand_id, x.brand_id),
    category_id = coalesce(x.cat_id, p.category_id),
    collection_id = co.id,
    code = coalesce(p.code, case when x.code is not null and not exists (select 1 from public.products o where o.code = x.code and o.id <> p.id) then x.code end),
    hsn_code = coalesce(p.hsn_code, (select c.hsn_code from public.product_categories c where c.id = x.cat_id)),
    gst_rate = coalesce(p.gst_rate, (select c.gst_rate from public.product_categories c where c.id = x.cat_id)),
    updated_at = now()
  from x, public.collections co
  where p.id = x.id and p.name = x.name and co.code = x.coll and co.brand_id = coalesce(p.brand_id, x.brand_id)
    and (x.cat is null or x.cat_id is not null)
    and coalesce((select o.code from public.collections o where o.id = p.collection_id), '-') = coalesce(x.was, '-')
  returning co.name
)
select name as collection, count(*) as products_moved from upd group by name;
