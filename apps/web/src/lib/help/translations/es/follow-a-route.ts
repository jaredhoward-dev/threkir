import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'follow-a-route',
	title: "Seguir una ruta",
	summary: "Elige una ruta guardada, mira en qué sentido va y deja que el teléfono te muestre y te diga cada giro y lo que falta.",
	sections: [
		{
			heading: "Elige una ruta y su sentido",
			blocks: [
				{ type: 'p', text: "Crea una ruta en la web o en el teléfono, o importa un archivo. Las rutas que añades en la web llegan solas al teléfono." },
				{
					type: 'steps',
					items: [
						"Abre la ruta en el teléfono. En el mapa, la flecha verde es la salida, la bandera roja es la meta y las flechas de la línea indican el camino. Un circuito tiene una sola bandera verde.",
						"Para ir en el otro sentido, activa **Correr en sentido inverso**. La línea, los giros y los marcadores cambian a la vez, y la ruta guardada se queda como está.",
						"Toca **Iniciar carrera**.",
					],
				},
				{ type: 'p', text: "También puedes empezar desde la página de carrera: toca el botón **Sin ruta** para ver tus rutas y, en **Marcadas**, las de otras personas que has marcado. Cuando eliges una ruta, el botón muestra su nombre." },
				{ type: 'note', tone: 'tip', text: "¿Vas a un lugar sin cobertura? Activa antes **Guardar sin conexión** en la página de la ruta y espera a que indique que el mapa está guardado." },
			],
		},
		{
			heading: "Qué te dice el mapa",
			blocks: [
				{
					type: 'list',
					items: [
						"La flecha y la distancia de la esquina superior izquierda del mapa son tu próximo giro. Una segunda flecha más pequeña indica que otro giro viene justo después.",
						"La etiqueta de la esquina superior derecha es lo que falta de la ruta. Hasta que llegas a la ruta muestra a qué distancia está, y en un circuito cuenta las vueltas.",
						"Si la distancia es aproximada, la señal GPS es débil y el teléfono la calcula con lo que has corrido.",
					],
				},
			],
		},
		{
			heading: "Giros hablados",
			blocks: [
				{ type: 'p', text: "Con **Indicaciones de voz giro a giro** activado, el teléfono dice cada giro con antelación y su distancia, y otra vez cuando llegas. Dos giros muy seguidos se dicen juntos. También avisa cuando la ruta está completada." },
			],
		},
		{
			heading: "Si te sales de la ruta",
			blocks: [
				{ type: 'p', text: "Cuando ya has entrado en la ruta y te alejas más de 40 metros, el teléfono te avisa y dice hacia dónde está. La flecha de arriba a la izquierda señala entonces el camino de vuelta. También te avisa cuando vuelves a ella." },
			],
		},
		{
			heading: "Puntos que venían en un archivo",
			blocks: [
				{ type: 'p', text: "Los avituallamientos, cortes y otros puntos de un archivo GPX se convierten en **Marcadores de ruta** en la ruta importada. En sentido inverso se omiten los cortes y objetivos contados desde la salida, porque corresponden al otro sentido." },
			],
		},
		{
			heading: "En un reloj",
			blocks: [
				{
					type: 'list',
					items: [
						"Wear OS: marca la ruta con **Marcar para mostrar en el reloj** y elígela en el reloj antes de empezar.",
						"Apple Watch: abre la ruta en tu iPhone, toca **Compartir** y luego **Enviar al Apple Watch**.",
					],
				},
				{ type: 'p', text: "El reloj muestra lo que falta y vibra cuando te sales de la ruta. Las flechas y los avisos de giro solo están en el teléfono." },
			],
		},
	],
	sources: {
		"title": "6b71180eb02fa43c",
		"summary": "8caa006df588a693",
		"s0.heading": "6a1203de8a73c559",
		"s0.b0": "fad92261610415b3",
		"s0.b1.i0": "3100da946ff3ceb7",
		"s0.b1.i1": "313f3248d6322bc2",
		"s0.b1.i2": "016b0466691c988f",
		"s0.b2": "129fe0495723935b",
		"s0.b3": "538a0d7fde7e7dc9",
		"s1.heading": "f714e82b7b534003",
		"s1.b0.i0": "4455f53714b5201e",
		"s1.b0.i1": "bcd78b5ecb35d802",
		"s1.b0.i2": "7403b1505450b752",
		"s2.heading": "6e4420cc80c054b4",
		"s2.b0": "50d17738a82a88d5",
		"s3.heading": "b8852e7be544e5e4",
		"s3.b0": "93a02b57078631e1",
		"s4.heading": "d2e803ad7e9ec955",
		"s4.b0": "d6d1fd8f487a915d",
		"s5.heading": "29dbbb6fed3c33df",
		"s5.b0.i0": "247f929481664e86",
		"s5.b0.i1": "3e4ed1a5fc65df90",
		"s5.b1": "67e1201de1889513"
	},
};
