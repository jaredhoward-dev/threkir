import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'recurring-events',
	title: 'Configurar un evento recurrente del club',
	summary: 'Convierte un evento del club en una serie semanal, quincenal o mensual, confirma tu asistencia a una sola fecha y cancela una ocurrencia sin tocar el resto.',
	sections: [
		{
			heading: 'Crear la serie',
			blocks: [
				{
					type: 'p',
					text: 'Los propietarios, administradores y organizadores de eventos del club pueden crear eventos. Un evento recurrente es un único evento que se repite, así que todo lo que rellenes se aplica a todas las fechas.',
				},
				{
					type: 'steps',
					items: [
						'Abre tu club en la web y selecciona **Nuevo evento**.',
						'Rellena el **Título**, la **Hora de inicio** y los demás datos como en un evento único. La hora de inicio que elijas es la primera fecha de la serie.',
						'En **Repetición**, elige **Semanal**, **Cada 2 semanas** o **Mensual** en lugar de **Una vez**.',
						'En una serie semanal o quincenal, elige los días de la semana en **En estos días:**. Una serie mensual se repite el mismo día del mes que la fecha de inicio.',
						'Decide cuándo termina la serie: pon una fecha en **Termina el**, un número de ocurrencias en **Termina tras**, o ambas cosas, y manda lo que llegue antes. Si dejas los dos vacíos, se sigue repitiendo.',
						'Selecciona **Crear evento**.',
					],
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'El patrón de repetición solo se puede elegir al crear el evento. **Editar evento** cambia el título, la hora, el punto de encuentro y los demás datos de toda la serie, pero no la frecuencia con la que se repite.',
				},
				{
					type: 'p',
					text: 'En la app móvil, toca **Crear evento** en la pestaña **Eventos** del club y elige **Semanal**, **Quincenal** o **Mensual** en **Repetición**. Una serie semanal o quincenal creada en el móvil se repite el mismo día de la semana que su fecha de inicio, así que usa la web para elegir otros días. La serie termina igual que en la web: indica **Termina el**, **Termina tras** o ambos, o deja los dos vacíos y seguirá repitiéndose.',
				},
			],
		},
		{
			heading: 'Confirmar asistencia a una fecha',
			blocks: [
				{
					type: 'p',
					text: 'Cada fecha de una serie tiene sus propias confirmaciones de asistencia, lista de asistentes, aforo y resultados.',
				},
				{
					type: 'steps',
					items: [
						'Abre el evento y escoge la fecha en **Elige una ocurrencia**, que en la app móvil aparece como **ELIGE UNA OCURRENCIA**. En la web se muestran las próximas fechas, y **Mostrar las 12 próximas** (el número indica cuántas fechas quedan) despliega todas las fechas del próximo año. La app móvil muestra desde el principio todas las fechas del próximo año.',
						'Elige **Me apunto**, **Quizás** o **No puedo** para esa fecha.',
					],
				},
				{
					type: 'p',
					text: 'Para añadir las fechas a tu propio calendario, selecciona **Añadir al calendario**: en la web está en el menú **Acciones del evento**, en la parte superior del evento, y en la app móvil es un botón en la pantalla del evento. En una serie puedes elegir **Añadir esta fecha** para una sola fecha o **Añadir toda la serie** para todas.',
				},
			],
		},
		{
			heading: 'Cancelar una ocurrencia',
			blocks: [
				{
					type: 'p',
					text: 'Si una fecha no puede celebrarse, cancela solo esa fecha y deja el resto de la serie como está.',
				},
				{
					type: 'steps',
					items: [
						'Abre el evento, en la web o en la app móvil, y elige la fecha que tienes que cancelar.',
						'En la web, abre **Acciones del evento**, en la parte superior del evento, y selecciona **Cancelar esta ocurrencia**. En la app móvil, abre el menú ⋮, en la parte superior de la pantalla del evento, y toca **Cancelar esta ocurrencia**.',
						'Añade un **Motivo (opcional)**, como un recorrido inundado o un día festivo, y confirma. Selecciona **Mantener** si cambias de opinión.',
					],
				},
				{
					type: 'p',
					text: 'Todas las personas que confirmaron su asistencia a esa fecha, tanto si iban, como si respondieron quizás o estaban en lista de espera, reciben una notificación. La fecha muestra **Esta ocurrencia se canceló.** y nadie puede confirmar asistencia a ella. Para recuperarla, selecciona **Restablecer esta ocurrencia**: en la web está debajo de ese mensaje y junto a cada fecha en la lista **Sesiones canceladas** que ven los organizadores, y en la app móvil es un botón en la pantalla de la fecha cancelada. El selector de fechas de la app móvil no muestra las fechas canceladas, así que, si ya no puedes llegar a ella desde ahí, restablécela en la web.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Para cancelar todas las fechas que quedan, selecciona **Cancelar toda la serie**, que está en **Acciones del evento** en la web y en el menú ⋮ en la app móvil: la serie termina en ese momento y se avisa a todas las personas que respondieron a una fecha próxima. **Eliminar evento** elimina todas las ocurrencias de la serie, no solo una.',
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Si el evento es una clase de pago, cancelar una ocurrencia reembolsa el importe completo a todas las personas inscritas en ella. Consulta [[guide:host-a-paid-yoga-class|Organizar una clase de pago de yoga]].',
				},
			],
		},
	],
	sources: {
		title: 'e613c3be8d106d58',
		summary: '16e60fe00d2cd802',
		's0.heading': '718e1069f51a2cb4',
		's0.b0': '3db51494677d6358',
		's0.b1.i0': '7b361a4f9398e384',
		's0.b1.i1': '17734b394312df43',
		's0.b1.i2': '0f73dbb856a7fa67',
		's0.b1.i3': 'a002823ae62a3df3',
		's0.b1.i4': 'e54a7bd9afd1d160',
		's0.b1.i5': 'ec48c553acdf742f',
		's0.b2': 'df7167c739a9ea9e',
		's0.b3': '10096160a5238aef',
		's1.heading': 'd0f06618475ee3d1',
		's1.b0': 'fb3d5e80f695a45d',
		's1.b1.i0': '91bb491fd4ade660',
		's1.b1.i1': 'e208d82edea8262f',
		's1.b2': 'e46ce793a62bda57',
		's2.heading': 'f95356ca142cc32c',
		's2.b0': '2836a3e020560d5f',
		's2.b1.i0': '72b1642f989ac9be',
		's2.b1.i1': '85abd1f16ec1ba47',
		's2.b1.i2': 'fa7eaa32d4fdc37a',
		's2.b2': '0d7428ca01fe2621',
		's2.b3': '80dbe0e36b504475',
		's2.b4': 'dfb7d75cf658eb0a',
	},
};
