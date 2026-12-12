import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'park-collections',
	title: "Colecciones de parques: marca parques, gana insignias, encuentra los cercanos",
	summary: "Qué es una colección, cómo un parque consigue su marca, por qué un parque con varias zonas cuenta una vez, los cuatro niveles de insignia y cómo funciona Parques cerca de ti.",
	sections: [
		{
			heading: "Qué es una colección de parques",
			blocks: [
				{ type: 'p', text: "Una colección de parques es una lista de parques que vas marcando al correr un recorrido de parque en cada uno: los parques nacionales de Estados Unidos, los parques de Virginia. Las encuentras en [[route:/collections|Colecciones de parques]] o en la franja bajo **Corre cuando quieras** en [[route:/races|Pruebas y recorridos]]. Cada tarjeta muestra cuántos parques tiene la lista y, si has iniciado sesión, cuántos has marcado, por ejemplo **4 de 32**." },
				{
					type: 'list',
					items: [
						"Una colección es una regla, no una lista fija. Cuando se añade un parque nuevo con un recorrido y encaja en la regla, entra en la lista por sí solo.",
						"La página de un parque indica, bajo **Parte de**, en qué colecciones está, con tu progreso en cada una.",
						"Abre una colección para ver su lista: cada parque, **Hecho** o **Todavía no**, y el día en que lo corriste. Sin sesión iniciada la lista también se muestra, con la línea **Inicia sesión para ver cuáles has corrido**.",
					],
				},
			],
		},
		{
			heading: "Cómo un parque consigue su marca",
			blocks: [
				{ type: 'p', text: "Un parque queda marcado cuando una carrera tuya se cronometra en cualquier recorrido de parque que contenga, con la misma regla que usan las insignias de parque: una carrera a pie, grabada o importada, que pasa por todos los puntos de control de un recorrido mientras el recorrido está abierto. El día que se muestra es el de la primera carrera así. No hay nada que pulsar: las marcas se calculan a partir de tus carreras cada vez que abres la lista." },
				{
					type: 'list',
					items: [
						"Un parque cargado como varias zonas es un solo parque. Las cinco zonas de Yellowstone son una sola marca, y la lista nombra el parque entero, con el número de zonas al lado.",
						"Un parque sin ningún recorrido abierto indica **Cerrado por ahora**. Sigue en la lista, pero no cuenta para el total hasta que un recorrido reabra, así que un cierre ni te bloquea ni deja un parque que nadie puede correr.",
						"Una carrera en un recorrido cerrado no recibe tiempo ni marca. Una marca conseguida con el recorrido abierto se mantiene solo mientras el recorrido está abierto.",
					],
				},
				{ type: 'note', tone: 'caution', text: "Una carrera se compara con los recorridos de parque en nuestros servidores poco después de guardarse o importarse. Una marca nueva puede tardar unos minutos en aparecer." },
			],
		},
		{
			heading: "Las insignias",
			blocks: [
				{ type: 'p', text: "Cada colección tiene su propia escalera de insignias con cuatro niveles, que se ganan con un cuarto, la mitad, tres cuartos y la totalidad de los parques que se pueden correr: bronce al 25 %, plata al 50 %, oro al 75 % y platino al 100 %. La proporción se calcula sobre los parques con un recorrido abierto, el mismo total que muestra la lista, así que la insignia y la lista siempre coinciden." },
				{
					type: 'list',
					items: [
						"Una insignia nunca se retira. Un parque añadido a la lista más tarde baja tu proporción, pero conservas cada nivel ganado.",
						"Una colección con menos de tres parques que se puedan correr no otorga ninguna insignia, por muchos que hayas corrido.",
						"Las insignias de colección aparecen con tus demás insignias en tu perfil y en el feed, con el nombre de la proporción de la lista y no de la colección, que la lista de al lado nombra.",
					],
				},
			],
		},
		{
			heading: "Parques cerca de ti",
			blocks: [
				{ type: 'p', text: "Al final de [[route:/collections|Colecciones de parques]], **Parques cerca de ti** enumera los parques con un recorrido más cercanos a un lugar. En la web, selecciona **Usar mi ubicación** y se le pedirá a tu navegador, o escribe una ciudad o un código postal en **Ciudad o código postal** y elige uno de los lugares que se ofrecen; solo se ofrecen lugares con un parque al alcance. En la app la lista parte de la última vista del mapa que miraste o de una ubicación que la app ya tiene, sin preguntar. Elige luego un radio bajo **En un radio de**: 25, 50, 100 o 200 km. Cada parque enlaza a su página y muestra a qué distancia está." },
				{ type: 'note', tone: 'tip', text: "La lista se calcula en tu dispositivo y el lugar solo sirve para ordenarla. Tu ubicación no se envía a ningún sitio; una ciudad o un código postal que escribas se busca con el proveedor de mapas, como cualquier búsqueda de lugares en la app. No se guarda nada, por eso no hay insignia por ello y no es una colección que puedas marcar." },
			],
		},
	],
	sources: {
		"title": "9d7c7cbeb557dd85",
		"summary": "6a2d866195638646",
		"s0.heading": "8117e33c7184fac2",
		"s0.b0": "fe242f569e438a7d",
		"s0.b1.i0": "bae41ef2c1491695",
		"s0.b1.i1": "eb4e1d38c42d11c6",
		"s0.b1.i2": "b32a128786edfa3c",
		"s1.heading": "edbda43bb70c0160",
		"s1.b0": "4b3df8135899d763",
		"s1.b1.i0": "e6b944bdfa8ca26c",
		"s1.b1.i1": "9925ac8aee2a73dc",
		"s1.b1.i2": "784757b1e62fb5e7",
		"s1.b2": "6315fba145b403f9",
		"s2.heading": "31806a16d01d14d7",
		"s2.b0": "00300fe59f2fd598",
		"s2.b1.i0": "2530583b27428f53",
		"s2.b1.i1": "59ac5c9ffafb2a54",
		"s2.b1.i2": "2f6994c9f75a77a4",
		"s3.heading": "9955cd5f6584476f",
		"s3.b0": "614283446814924a",
		"s3.b1": "3a0454d49986641a",
	},
};
