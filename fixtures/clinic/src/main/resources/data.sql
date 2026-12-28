insert into types values (1, 'cat'), (2, 'dog'), (3, 'lizard');
insert into owners (first_name, last_name, city, telephone) values ('George', 'Franklin', 'Madison', '6085551023'), ('Betty', 'Davis', 'Sun Prairie', '6085551749'), ('Harold', 'Davis', 'Windsor', '6085558763'), ('Zoë', 'Ångström', 'Madison', '6085553198'), ('Maria', 'Escobito', 'Madison', '6085557683');
insert into pets (name, birth_date, type_id, owner_id) values ('Leo', '2010-09-07', 1, 1), ('Basil', '2012-08-06', 2, 2), ('Rosy', '2011-04-17', 2, 3), ('Iggy', '2010-11-30', 3, 3), ('Jewel', '2010-03-07', 2, 4);
insert into visits (pet_id, visit_date, description) values (4, '2013-01-01', 'rabies shot'), (1, '2013-01-04', 'spayed'), (1, '2013-01-02', 'neutered');
