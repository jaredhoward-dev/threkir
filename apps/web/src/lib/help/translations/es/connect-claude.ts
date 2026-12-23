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
					text: 'Las apps conectadas son para miembros de 18 años o más, y antes tienes que haber confirmado tu edad en Threkir.',
				},
			],
		},
		{
			heading: 'Lo que Claude puede ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Los resúmenes de tus carreras: fecha, tipo de actividad, distancia, tiempo, ritmo, tiempo y ritmo en movimiento, desnivel, parciales por kilómetro y por milla, vueltas, si escribiste la carrera a mano y si la terminaste.',
						'Tus totales semanales, tus competiciones y tus marcas personales.',
						'Tus objetivos: tu objetivo de distancia semanal, tus otros objetivos de carrera, y la competición objetivo y el tiempo objetivo de tu plan de entrenamiento actual.',
						'Tu plan de entrenamiento: entrenamientos pasados y próximos con sus pasos y notas, cómo se completó cada uno, y si el plan lo escribiste tú, un entrenador o una plantilla. Una nota que menciona la frecuencia cardiaca se retiene.',
						'Tus sesiones guiadas, y tus entrenamientos de gimnasio (ejercicios, series, repeticiones y cargas) y tus rutinas de gimnasio.',
						'Solo si diste tu consentimiento para datos de salud: la puntuación de check-in (0 a 10) que diste antes de una sesión guiada, con su pregunta.',
						'Solo si diste tu consentimiento para datos de salud: tu registro de comidas (alimentos, calorías y nutrientes de cada comida, y los totales de cada día), el agua que registraste cada día, y tus objetivos diarios de nutrición con lo que te queda de ellos.',
					],
				},
			],
		},
		{
			heading: 'Lo que Claude puede cambiar',
			blocks: [
				{
					type: 'p',
					text: 'Cada cambio de abajo funciona solo cuando Threkir lo activa. La pantalla de consentimiento los muestra todos, así que lo aceptas todo una sola vez.',
				},
				{
					type: 'list',
					items: [
						'Tus propios planes de sesión: crearlos, editarlos y eliminarlos. Los planes de club y todo lo demás quedan como están.',
						'Rutinas de gimnasio: crearlas con sus ejercicios, series, repeticiones y cargas, y eliminar las que creó. Las rutinas que hiciste tú quedan como están.',
						'Tu registro de comidas, solo si diste tu consentimiento para datos de salud: añadir entradas (alimento, comida, hora, calorías y nutrientes), y cambiar o eliminar las entradas que añadió en los últimos 30 días. No puede cambiar las entradas que registraste tú.',
						'Tu entrenamiento: registrar una carrera que le digas que hiciste (sin GPS ni frecuencia cardiaca), y mover, editar, añadir u omitir entrenamientos planificados. También puede preparar un plan completamente nuevo, que solo empieza cuando tú lo inicias en la app. Un cambio se puede deshacer hasta que el entrenamiento esté hecho o se vuelva a cambiar, y un plan de tu entrenador va primero a tu entrenador salvo que elijas otra cosa.',
						'Una carrera que registra recibe tu visibilidad por defecto para carreras nuevas: si es pública, cualquiera puede verla y se avisa a tus seguidores.',
						'Tus objetivos, solo después de que digas que sí: tu objetivo de distancia semanal y tus otros objetivos de carrera, que puede fijar, cambiar o quitar. Cada cambio se puede deshacer. La competición objetivo y el tiempo objetivo de tu plan solo cambian a través de tu plan.',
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
						'Tus recorridos GPS o por dónde corriste.',
						'Tu frecuencia cardiaca.',
						'Las carreras importadas de Strava o Garmin, o cualquier cosa de Apple Salud o Health Connect. Claude solo sabe cuántas quedaron fuera de una semana, un día o una revisión del plan, si una es más rápida que una marca que muestra, qué entrenamientos planificados completó una, y si una se solapa con una carrera que intenta registrar.',
						'Tu peso, tu altura, tu edad y tu sexo, aunque tu objetivo de proteína sigue tu peso.',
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
						'En la web o en la app, abre [[route:/settings/integrations|Integraciones]] en Configuración.',
						'En **Apps conectadas**, busca Claude, selecciona **Quitar acceso** y confirma.',
					],
				},
				{
					type: 'p',
					text: 'Claude pierde el acceso al instante. Para volver a usarlo, conéctalo de nuevo desde Claude.',
				},
				{
					type: 'p',
					text: 'Si conectaste Claude desde varios sitios, la tarjeta en la web muestra cada conexión con su fecha y la dirección a la que te devuelve. Selecciona **Quitar** para quitar una, o **Quitar acceso** para quitarlas todas.',
				},
				{
					type: 'p',
					text: 'Threkir te envía un correo cada vez que se conecta una app a tu cuenta, para que puedas quitar una que no reconozcas.',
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
		's0.b2': '2be4827d773de564',
		's1.heading': '9de94b078fc1b438',
		's1.b0.i0': '0af85c0ef3c89f82',
		's1.b0.i1': '499906be736aa46f',
		's1.b0.i2': '94893a11914c47e3',
		's1.b0.i3': '0f19961256fcfd48',
		's1.b0.i4': 'c8871974cf10cc34',
		's1.b0.i5': '5d847328cca2f49a',
		's1.b0.i6': '97ab9ea4a91593bc',
		's2.heading': '8f5a043812a2a1a5',
		's2.b0': '5f3782058b743669',
		's2.b1.i0': 'f5c4be1cdc77bfe9',
		's2.b1.i1': '7329464d93b7c1ed',
		's2.b1.i2': '4ec1c7d27a66f5cf',
		's2.b1.i3': '6a20c6d855a31a77',
		's2.b1.i4': '9106320f40cae592',
		's2.b1.i5': 'db237191a0159a48',
		's3.heading': '1c45695d70e34218',
		's3.b0.i0': 'e097a8ee8903e42b',
		's3.b0.i1': 'b2e0a2eaaeb3ecb2',
		's3.b0.i2': '61f197c5a940d769',
		's3.b0.i3': 'a149482a1ecb1ea6',
		's3.b1': 'cd50f859cfb2e2fb',
		's4.heading': 'e5b80a9287804799',
		's4.b0.i0': '90b29c6cefeaa3c8',
		's4.b0.i1': 'd31515448c9ae7f8',
		's4.b1': '0c59a7140cb62c0c',
		's4.b2': '0aed2da779dd93c4',
		's4.b3': 'e5417af0e192a04d',
	},
};
