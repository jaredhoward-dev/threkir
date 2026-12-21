import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'connect-claude',
	title: 'Conecta Claude a tu entrenamiento',
	summary: 'Deja que Claude lea tus carreras y tu plan, consulta qué puede y qué no puede ver o cambiar, y quítale el acceso cuando quieras.',
	sections: [
		{
			heading: 'Conectar Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'En Claude, en la web o en la app de escritorio, abre Configuración, luego Conectores, y añade un conector personalizado con esta dirección: https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp',
						'Elige Conectar. Claude te lleva a Threkir; inicia sesión si te lo pide.',
						'Threkir muestra qué app lo pide, la dirección a la que te devolverá y todo lo que podrá ver y cambiar. Permítelo solo si empezaste la conexión tú mismo desde esa dirección.',
						'Selecciona **Permitir acceso** para conectar o **Rechazar** para detenerlo. En ambos casos vuelves a Claude.',
					],
				},
				{
					type: 'p',
					text: 'Una vez conectado, Claude puede usar tu entrenamiento en cualquier chat, también en la app de Claude para el móvil. Pregúntale, por ejemplo, cómo te fue la semana o qué tiene tu plan para mañana.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Las apps conectadas son para miembros de 18 años o más, y antes tienes que haber confirmado tu edad en Threkir. Para usar Threkir en Claude Code, añádelo en Claude como se indica arriba e inicia sesión en Claude Code con la misma cuenta de Claude. Añadir esta dirección directamente en Claude Code todavía no funciona.',
				},
			],
		},
		{
			heading: 'Lo que Claude puede ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Los resúmenes de tus carreras: fecha, tipo de actividad, distancia, tiempo, ritmo, tiempo en movimiento y ritmo en movimiento, desnivel, parciales y vueltas.',
						'Tus totales semanales, tus objetivos, tus competiciones y tus marcas personales.',
						'Tu plan de entrenamiento, pasado y futuro, con los pasos y las notas de cada entrenamiento. Una nota que menciona la frecuencia cardíaca no se envía.',
						'Tus sesiones guiadas, tus entrenamientos de gimnasio (ejercicios, series, repeticiones y cargas) y tus rutinas de gimnasio.',
						'Solo si has dado tu consentimiento para datos de salud: tu diario de comidas, el agua que registraste cada día, tus objetivos de nutrición diarios y la puntuación de estado que diste antes de una sesión guiada.',
					],
				},
			],
		},
		{
			heading: 'Lo que Claude puede cambiar',
			blocks: [
				{
					type: 'p',
					text: 'Claude solo puede hacer cambios donde Threkir los ha activado. La pantalla de consentimiento los enumera, así que lo aceptas todo una sola vez.',
				},
				{
					type: 'list',
					items: [
						'Tus propios planes de sesión: crearlos, editarlos y eliminarlos.',
						'Tu diario de comidas, si has dado tu consentimiento para datos de salud: añadir comidas, y cambiar o eliminar las comidas que añadió en los últimos 30 días.',
						'Tu entrenamiento: registrar una carrera que le cuentes, y mover, editar, añadir u omitir entrenamientos planificados. Un cambio se puede deshacer hasta que el entrenamiento esté hecho o se vuelva a cambiar, y un cambio en un plan de tu entrenador le llega primero a tu entrenador, salvo que elijas otra cosa. También puede preparar un plan nuevo completo, que solo empieza cuando tú lo inicias en la app.',
						'Tu objetivo de distancia semanal y tus otros objetivos de carrera, solo después de que digas que sí: fijarlos, cambiarlos o eliminarlos. Cada cambio se puede deshacer.',
						'Tus rutinas de gimnasio: crear nuevas y eliminar las que haya creado. Las rutinas que hiciste tú quedan como están.',
					],
				},
			],
		},
		{
			heading: 'Lo que Claude no puede ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Tus recorridos GPS ni por dónde corriste.',
						'Tu frecuencia cardíaca.',
						'Nada de cuatro fuentes: Apple Health, Health Connect, Strava y Garmin. Claude solo sabe algunos datos sobre ellas, como cuántas actividades quedaron fuera de una semana, para poder avisarte cuando falten algunas.',
						'Tu peso, tu altura, tu edad y tu sexo.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Como esas cuatro fuentes quedan fuera, los totales semanales de Claude pueden ser menores que los de la app. Consulta [[guide:your-data-and-privacy|Tus datos y tu privacidad]] para saber cómo trata Threkir tus datos.',
				},
			],
		},
		{
			heading: 'Desconectar Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'En la web, abre [[route:/settings/integrations|Integraciones]] en Configuración.',
						'En **Apps conectadas**, busca Claude, selecciona **Quitar acceso** y confirma.',
					],
				},
				{
					type: 'p',
					text: 'Claude pierde el acceso al instante. Para volver a usarlo, conéctalo de nuevo desde Claude.',
				},
			],
		},
	],
	sources: {
		'title': '243429f98990f181',
		'summary': 'a62dd741e093c021',
		's0.heading': 'afbabbba4f2d2481',
		's0.b0.i0': '7e474de1af2372a0',
		's0.b0.i1': '9482f2ecd0dba5e3',
		's0.b0.i2': '83259a825df789f9',
		's0.b0.i3': '567f0bfda9b46a03',
		's0.b1': '955f6395e9720d9f',
		's0.b2': 'd6d42c3a6d02baee',
		's1.heading': '9de94b078fc1b438',
		's1.b0.i0': '7be3a2824944a98b',
		's1.b0.i1': 'a3f85f8691a60cab',
		's1.b0.i2': 'f4027332b856dfed',
		's1.b0.i3': 'a39e0cf3717de8bb',
		's1.b0.i4': '9efded42bad3aa5a',
		's2.heading': '8f5a043812a2a1a5',
		's2.b0': '7f95f67b77f9b049',
		's2.b1.i0': '516994425ad515d4',
		's2.b1.i1': 'fad78ac9ccfa371b',
		's2.b1.i2': 'f6086a82db2c864f',
		's2.b1.i3': '44fab601485f352c',
		's2.b1.i4': 'a5b3df8957d8fb59',
		's3.heading': '1c45695d70e34218',
		's3.b0.i0': 'e097a8ee8903e42b',
		's3.b0.i1': 'b2e0a2eaaeb3ecb2',
		's3.b0.i2': 'a5e7b9b14129cf11',
		's3.b0.i3': '2b6cd5c37e365cc3',
		's3.b1': 'cd50f859cfb2e2fb',
		's4.heading': 'e5b80a9287804799',
		's4.b0.i0': '444fa84698007fb7',
		's4.b0.i1': 'd31515448c9ae7f8',
		's4.b1': '0c59a7140cb62c0c',
	},
};
