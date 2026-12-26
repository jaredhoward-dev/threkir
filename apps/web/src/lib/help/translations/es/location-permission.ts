import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'location-permission',
	title: 'Acceso a la ubicación para registrar carreras',
	summary: 'Qué opción de ubicación elegir en Android y en iPhone, qué supone cada una para tus carreras y cómo cambiarla más adelante en los ajustes.',
	sections: [
		{
			heading: 'Por qué la app pide tu ubicación',
			blocks: [
				{
					type: 'p',
					text: 'Tu ubicación dibuja el mapa de una carrera y mide su distancia y su ritmo. Sin ella, una carrera sigue registrando tiempo y pasos, pero sin mapa, distancia ni ritmo.',
				},
				{
					type: 'p',
					text: 'Se te pregunta durante la configuración: en la página **Acceso a la ubicación**, al tocar **Siguiente** se abre la solicitud de tu móvil. Si la rechazas, la app te lo indica y te ofrece **Abrir ajustes**. Si aún no has respondido cuando tocas **INICIAR**, tu móvil vuelve a preguntar.',
				},
				{
					type: 'p',
					text: 'Si la ubicación está desactivada o bloqueada cuando tocas **INICIAR**, la app muestra **¿Empezar sin GPS?** con tres opciones: **Registrar solo el tiempo** inicia una carrera sin mapa, distancia ni ritmo, **Abrir ajustes** te deja arreglarlo antes y **Cancelar** te lleva de vuelta. Mientras el GPS sigue buscando puedes empezar enseguida, o tocar **¿Corres en interiores?** en la pantalla de carrera para registrar una carrera en interiores sin mapa, en la que la ubicación no se usa para la distancia.',
				},
			],
		},
		{
			heading: 'En Android',
			blocks: [
				{
					type: 'p',
					text: 'La primera solicitud de Android solo puede dar acceso mientras usas la app. Para que la carrera se siga registrando con la pantalla apagada hace falta **Permitir siempre** (en algunos móviles, «Permitir todo el tiempo»), y Android solo deja elegirlo en los ajustes.',
				},
				{
					type: 'steps',
					items: [
						'En la solicitud, deja seleccionada **Precisa** y toca **Mientras se usa la aplicación**.',
						'En la pantalla de carrera, toca la línea de aviso, que dice algo como **1 cosa limita esta carrera**. Debajo de **Permitir la ubicación todo el tiempo**, toca **Abrir ajustes**.',
						'En **Permisos**, toca **Ubicación**, elige **Permitir siempre** y vuelve a la app.',
					],
				},
				{
					type: 'p',
					text: 'Si te saltas este paso, la carrera se registra con normalidad mientras la app está en pantalla. Con la pantalla apagada o en otra app, Android puede dejar de enviar tu ubicación: el reloj sigue corriendo y no se pierde nada de lo ya registrado, pero la distancia que recorres mientras tanto no se cuenta. Cuando ocurre, al volver aparece un mensaje que empieza por **La distancia fuera de pantalla no se contó, pero el tiempo sí**, con un botón **Ajustes**.',
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Cada elemento de esa lista tiene **No recordármelo**, que lo oculta. El de la ubicación todo el tiempo solo vuelve si habías permitido el acceso todo el tiempo y después se retiró, por ejemplo porque Android restablece los permisos de las apps que no abres desde hace tiempo.',
				},
				{
					type: 'list',
					items: [
						'Con **Aproximada**, la ubicación es demasiado imprecisa para medir una carrera: verás **Ubicación aproximada — distancia en pausa** durante toda la carrera. Antes de empezar, la pantalla de carrera te avisa de que la ubicación exacta está desactivada, con **Permitir** o **Abrir ajustes** para arreglarlo.',
						'**Solo esta vez** sirve para la carrera que vas a empezar, y la próxima vez se te vuelve a preguntar.',
						'Con **No permitir**, las carreras solo registran tiempo y pasos.',
					],
				},
			],
		},
		{
			heading: 'En iPhone',
			blocks: [
				{
					type: 'p',
					text: 'En iPhone basta con el acceso mientras usas la app: una carrera sigue registrándose con la pantalla bloqueada o mientras usas otra app. La app nunca pide **Siempre**, y no lo necesitas.',
				},
				{
					type: 'steps',
					items: [
						'En la solicitud, toca **Permitir al usarse la app**.',
						'Deja activada la ubicación exacta en la solicitud. Sin ella, tu posición es demasiado imprecisa para medir la distancia, y la carrera muestra **Ubicación aproximada — distancia en pausa**.',
					],
				},
				{
					type: 'p',
					text: '**Permitir una vez** sirve solo para esta carrera, y la próxima vez se te vuelve a preguntar. Con **No permitir**, las carreras solo registran tiempo y pasos.',
				},
			],
		},
		{
			heading: 'Ahorro de batería',
			blocks: [
				{
					type: 'note',
					tone: 'caution',
					text: 'Algunos móviles Android (Samsung, Xiaomi, OnePlus y otros) suspenden las apps para ahorrar batería, lo que puede detener el registro de una carrera larga con la pantalla apagada, incluso con **Permitir siempre**. La misma lista de la pantalla de carrera muestra **Mantener la grabación activa en segundo plano**: toca **Abrir ajustes** y excluye Threkir de la optimización de batería. Si tocaste **No recordármelo**, abre la página de la app en los ajustes de tu móvil, toca **Batería** y elige **Sin restricciones**. Los nombres cambian un poco según el fabricante.',
				},
			],
		},
		{
			heading: 'Cambiarlo más adelante',
			blocks: [
				{
					type: 'p',
					text: 'En Android:',
				},
				{
					type: 'steps',
					items: [
						'Abre los **Ajustes** de tu móvil y toca **Aplicaciones** y luego **Threkir**.',
						'Toca **Permisos** y luego **Ubicación**.',
						'Elige **Permitir siempre** y activa **Usar ubicación precisa**.',
					],
				},
				{
					type: 'p',
					text: 'En iPhone:',
				},
				{
					type: 'steps',
					items: [
						'Abre **Ajustes** › **Privacidad y seguridad** › **Localización** y comprueba que **Localización** está activada.',
						'Toca **Threkir** y elige **Cuando se use la app**.',
						'Activa **Ubicación exacta**.',
					],
				},
				{
					type: 'p',
					text: 'Si la ubicación está desactivada o bloqueada, la pantalla de carrera te lo indica antes de empezar, y su botón **Activar ubicación** o **Abrir ajustes** te lleva al sitio adecuado.',
				},
			],
		},
		{
			heading: 'Qué hace la app con tu ubicación',
			blocks: [
				{
					type: 'list',
					items: [
						'La lee mientras registras una carrera y cuando un mapa se centra en ti, por ejemplo al crear una ruta o colocar una zona de privacidad. No te sigue entre carreras.',
						'En Android, una notificación se muestra mientras se registra una carrera, si permites las notificaciones.',
						'La traza de una carrera se queda en tu móvil hasta que se sincroniza con tu cuenta o la compartes, y quién puede verla depende de tus ajustes de privacidad: consulta [[guide:your-data-and-privacy|tus datos y tu privacidad]].',
						'Para ocultar dónde vives, configura [[guide:privacy-zones|zonas de privacidad]]. Tu posición en directo solo se comparte si activas el [[guide:live-tracking-and-safety|seguimiento en directo]].',
					],
				},
			],
		},
	],
	sources: {
		'title': '583816a170012c19',
		'summary': '56769a6e224ff156',
		's0.heading': '794b04c19c7668d8',
		's0.b0': 'af2524b060ff7e41',
		's0.b1': 'c284fdcda9ac3dc8',
		's0.b2': 'c451286a4f14ac8b',
		's1.heading': 'd085d4c0606e9a65',
		's1.b0': 'f87947ee024ca95d',
		's1.b1.i0': '74eca884f8eb053b',
		's1.b1.i1': '7610ed0394f050aa',
		's1.b1.i2': 'cd926bc8428f270d',
		's1.b2': 'd1b145047037e00b',
		's1.b3': 'f535b840cbcf1b61',
		's1.b4.i0': '4817bd426d21e0e7',
		's1.b4.i1': 'd35c46ecb6f1579e',
		's1.b4.i2': '09d7ce333fe83b8c',
		's2.heading': '873081b6807b4197',
		's2.b0': '6912b4c52f4c4037',
		's2.b1.i0': '302121c948975146',
		's2.b1.i1': '5776de36117755b3',
		's2.b2': 'dd5515e417bcce18',
		's3.heading': 'd91eca07ad12c491',
		's3.b0': '5cc4a121cd314fc7',
		's4.heading': '8489bd921c93cd06',
		's4.b0': '8a324e6ccca0ee87',
		's4.b1.i0': '682f9bd3caa2bb73',
		's4.b1.i1': '8cad8da0c6d30e3e',
		's4.b1.i2': '007cea366706e1e4',
		's4.b2': '1eb507e8f5d10b2b',
		's4.b3.i0': '29ad09bb32235340',
		's4.b3.i1': '54f8b50ec24d5250',
		's4.b3.i2': '4bbab96422f563b9',
		's4.b4': '75acf02e75eefb79',
		's5.heading': '11a805eb39c14582',
		's5.b0.i0': 'e4acbdfc462c84a6',
		's5.b0.i1': '1a49253f9adf5652',
		's5.b0.i2': '79d0adcf35c722c0',
		's5.b0.i3': 'f79c6d8e7f96a30f',
	},
};
