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
			heading: 'Lo que una app conectada puede ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Los resúmenes de tus carreras: fecha, tipo de actividad, distancia, tiempo, ritmo, tiempo en movimiento y ritmo en movimiento, desnivel, parciales y vueltas.',
						'Tus totales semanales, tus objetivos, tus pruebas y tus marcas personales.',
						'Tu plan de entrenamiento, pasado y futuro, con los pasos y las notas de cada entrenamiento. Una nota que menciona la frecuencia cardíaca no se envía.',
						'Tus sesiones guiadas, tus entrenamientos de gimnasio (ejercicios, series, repeticiones y cargas) y tus rutinas de gimnasio.',
						'Solo si has dado tu consentimiento de datos de salud: tu registro de comidas, el agua que registraste cada día, tus objetivos de nutrición diarios y la puntuación de estado que diste antes de una sesión guiada.',
						'Solo cuando Threkir lo active, y solo para una app en la que tú lo actives: los títulos y las notas de tus carreras. Es una elección aparte para cada app, desactivada hasta que la actives, porque las notas pueden contener datos de salud. Un título o una nota que menciona la frecuencia cardíaca no se envía.',
						'Solo cuando Threkir lo active: tus zapatillas y bicicletas, el nombre y la distancia de tus rutas guardadas, tus insignias, rachas y desafíos, y tus unidades, el primer día de tu semana y tu actividad predeterminada.',
						'Solo cuando Threkir lo active, y solo si has dado tu consentimiento de datos de salud: tus puntuaciones de preparación y de carga de entrenamiento, y tus comidas guardadas, recetas y plan de nutrición.',
					],
				},
			],
		},
		{
			heading: 'Lo que una app conectada puede cambiar',
			blocks: [
				{
					type: 'p',
					text: 'Una app conectada solo puede hacer cambios donde Threkir los ha activado. La pantalla de consentimiento los enumera antes de que la conectes.',
				},
				{
					type: 'list',
					items: [
						'Tus propios planes de sesión: crearlos, editarlos y eliminarlos.',
						'Tu registro de comidas, si has dado tu consentimiento de datos de salud: añadir comidas, y cambiar o eliminar las comidas que añadió en los últimos 30 días.',
						'Tu entrenamiento: registrar una carrera que le cuentes, y mover, editar, añadir u omitir entrenamientos planificados. Un cambio se puede deshacer hasta que el entrenamiento esté hecho o se vuelva a cambiar, y un cambio en un plan de tu entrenador le llega primero a tu entrenador, salvo que elijas otra cosa. La app conectada puede quitar una carrera que ella misma haya registrado si no la has cambiado desde entonces. También puede preparar un plan nuevo completo, que solo empieza cuando tú lo inicias en la app.',
						'Tu objetivo de distancia semanal y tus otros objetivos de carrera, solo después de que digas que sí: fijarlos, cambiarlos o eliminarlos. Cada cambio se puede deshacer.',
						'Tus rutinas de gimnasio: crear nuevas y eliminar las que haya creado.',
						'Solo cuando Threkir lo active: registrar un entrenamiento de gimnasio o una sesión guiada que le cuentes, y quitar lo que haya registrado si no lo has cambiado desde entonces.',
						'Solo cuando Threkir lo active, y solo si has dado tu consentimiento de datos de salud: guardar un peso corporal que le digas.',
						'Solo cuando Threkir lo active: marcar un entrenamiento planificado como hecho o no hecho; pausar, reanudar o renombrar un plan; añadir o cambiar una prueba y su tiempo objetivo; y añadir zapatillas y bicicletas.',
						'Solo cuando Threkir lo active, y solo si has dado tu consentimiento de datos de salud: añadir el agua que le digas que bebiste, y cambiar o eliminar el agua que haya añadido en los últimos 30 días. Esto no le permite cambiar el agua que has añadido tú.',
						'Solo cuando Threkir lo active, y solo si has dado tu consentimiento de datos de salud: registrar una de tus comidas guardadas o recetas. Esto no le permite cambiar la comida guardada ni la receta.',
						'Solo cuando Threkir lo active, y solo si has dado tu consentimiento de datos de salud: crear un plan de nutrición si no sigues ninguno. No puede cambiar ni eliminar un plan de nutrición.',
					],
				},
			],
		},
		{
			heading: 'Editar y eliminar lo que registraste tú',
			blocks: [
				{
					type: 'p',
					text: 'Una app conectada no puede editar ni eliminar las carreras, entrenamientos de gimnasio, rutinas, sesiones guiadas terminadas y comidas que registraste tú, salvo que lo permitas. Podrás hacerlo solo cuando Threkir lo active. A partir de entonces funciona así:',
				},
				{
					type: 'list',
					items: [
						'Solo cuando Threkir lo active, eliges un nivel para cada app: solo lectura; añadir; o añadir, editar y eliminar. Si después Threkir activa algo que no aparecía en la pantalla de consentimiento de una app conectada, queda desactivado para esa app hasta que la conectes de nuevo o lo permitas.',
						'En la mayoría de estos cambios, Threkir te pregunta antes de hacerlos, y tú lo apruebas en el chat o en Threkir. Solo cuando Threkir lo active, la pregunta podrá aparecer en el chat. Viene de Threkir y muestra lo que tienes ahora y cómo quedaría. Solo cuenta tu propia respuesta. Si no respondes, no cambia nada: la pregunta espera 24 horas en **Pendiente de tu respuesta**, en **Cuenta**, dentro de Ajustes. Unos pocos cambios se hacen al momento. Estos los puedes deshacer: retirar unas zapatillas o una bicicleta, indicar con qué zapatillas o bicicleta hiciste una carrera, renombrar una ruta guardada, vincular una carrera a ella. Terminar un plan no se puede deshacer, así que Threkir siempre te pregunta antes: tu plan solo termina si dices que sí.',
						'Lo que la app elimina se queda 28 días en **Eliminados recientemente**, en **Cuenta**, dentro de Ajustes. Puedes restaurarlo, o eliminarlo definitivamente en cualquier momento. Consulta [[guide:your-data-and-privacy|Tus datos y tu privacidad]].',
						'Las actividades de Salud de Apple, Salud conectada, Strava y Garmin quedan como están. También la distancia y el tiempo de una carrera que grabaste.',
						'Con el último nivel también puede cambiar tus zapatillas, bicicletas, rutas guardadas, agua registrada, comidas guardadas, recetas, unidades, primer día de la semana y actividad predeterminada.',
					],
				},
			],
		},
		{
			heading: 'Lo que una app conectada no puede ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Tus recorridos GPS ni por dónde corriste.',
						'Tu frecuencia cardíaca.',
						'Nada de cuatro fuentes: Salud de Apple, Salud conectada, Strava y Garmin. Una app conectada solo sabe algunos datos sobre ellas, como cuántas actividades quedaron fuera de una semana, para poder avisarte cuando falten algunas.',
						'Tu peso, tu altura, tu edad y tu sexo.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Como esas cuatro fuentes quedan fuera, los totales semanales de una app conectada pueden ser menores que los de Threkir. Consulta [[guide:your-data-and-privacy|Tus datos y tu privacidad]] para saber cómo trata Threkir tus datos.',
				},
			],
		},
		{
			heading: 'Desconectar una app',
			blocks: [
				{
					type: 'steps',
					items: [
						'En la web, abre [[route:/settings/integrations|Integraciones]] en Ajustes.',
						'En **Apps conectadas**, busca la app, selecciona **Quitar acceso** y confirma.',
					],
				},
				{
					type: 'p',
					text: 'La app pierde el acceso al instante. Para volver a usarla, conéctala de nuevo desde esa app.',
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
		's1.heading': '2e1291aa439efb1c',
		's1.b0.i0': '7be3a2824944a98b',
		's1.b0.i1': 'a3f85f8691a60cab',
		's1.b0.i2': 'f4027332b856dfed',
		's1.b0.i3': 'a39e0cf3717de8bb',
		's1.b0.i4': '9efded42bad3aa5a',
		's1.b0.i5': '420724303ab577c0',
		's1.b0.i6': 'eb28db4dfa83e03f',
		's1.b0.i7': 'da9db59c998938bf',
		's2.heading': 'c6c431deae8bd02c',
		's2.b0': '93ec7ebd022f6e0e',
		's2.b1.i0': '516994425ad515d4',
		's2.b1.i1': 'fad78ac9ccfa371b',
		's2.b1.i2': '0f351b994abbfcb6',
		's2.b1.i3': '44fab601485f352c',
		's2.b1.i4': '1655523eb54383bb',
		's2.b1.i5': '7780e86679692e75',
		's2.b1.i6': 'bb6dfccffc38d8c0',
		's2.b1.i7': '223c71b7128210b7',
		's2.b1.i8': '6def49498f387157',
		's2.b1.i9': 'f46549de63c02e2e',
		's2.b1.i10': '8fa49ce2ebc5848f',
		's3.heading': 'cc8afd6e855b7d29',
		's3.b0': '7de1ebcaa92433c0',
		's3.b1.i0': '39ffe2ebde18564a',
		's3.b1.i1': 'ede4f7346e11902f',
		's3.b1.i2': '407a4961140c83a6',
		's3.b1.i3': '32523a7b9225867c',
		's3.b1.i4': 'd2fdd25b4fad99ac',
		's4.heading': '67feff885012246b',
		's4.b0.i0': 'e097a8ee8903e42b',
		's4.b0.i1': 'b2e0a2eaaeb3ecb2',
		's4.b0.i2': '05edcff2de08ddfa',
		's4.b0.i3': '2b6cd5c37e365cc3',
		's4.b1': 'ef16fc85624d833a',
		's5.heading': '74deb654c313954d',
		's5.b0.i0': '444fa84698007fb7',
		's5.b0.i1': 'fc8d53f95c0e7fa5',
		's5.b1': '9a70ab5e7b789189',
	},
};
